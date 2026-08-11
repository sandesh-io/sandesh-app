"use client";

import { useCallback, useEffect, useId, useState } from "react";
import { api } from "@/lib/api";
import { Badge, Button, EmptyState, ErrorRetry, Field, Modal, Skeleton, TextArea, TextInput } from "@/components/ui";
import { LineBusinessProfile, LineBusinessProfileResponse, PhoneNumber } from "@/lib/types";

/**
 * The WhatsApp business profile for ONE line: the about text, description,
 * address, contact email, websites and category a customer sees when they tap
 * the business name in a chat. Meta scopes it to the phone number, so every
 * line carries its own.
 *
 * Unrelated to the auto-reply business profile under Settings → Automation,
 * which is notes for the AI and never leaves Sandesh. The names collide at
 * Meta's end too; the copy in here never borrows a word from that one.
 *
 * Two rules shape the whole component:
 *
 *   1. ONLY SEND WHAT THEY TOUCHED. Meta treats every field it receives as the
 *      new value, so a blank for something the customer never edited blanks it
 *      on their live profile. Every save diffs the form against the profile
 *      Meta last told us it holds and PATCHes the difference — nothing else.
 *   2. THE RESPONSE IS THE TRUTH. The server writes and then re-reads, because
 *      Meta normalises: it trims, resolves a category, can drop a website. The
 *      form is re-seeded from that response, and anything Meta stored
 *      differently from what was submitted is said out loud, quietly.
 *
 * Values are never validated locally — Meta owns the limits and the category
 * vocabulary, both of which move. Its refusal is shown verbatim.
 */

type TextKey = "about" | "description" | "address" | "email" | "vertical";

const TEXT_KEYS: readonly TextKey[] = ["about", "description", "address", "email", "vertical"];

const FIELD_LABEL: Record<TextKey | "websites", string> = {
  about: "About",
  description: "Description",
  address: "Address",
  email: "Contact email",
  vertical: "Business category",
  websites: "Websites",
};

/**
 * Common values only. Meta's vertical vocabulary moves, so this is a shortcut
 * list on an input that stays free text — never a closed set of choices.
 */
const COMMON_VERTICALS: { value: string; label: string }[] = [
  { value: "APPAREL", label: "Apparel" },
  { value: "AUTO", label: "Automotive" },
  { value: "BEAUTY", label: "Beauty, spa and salon" },
  { value: "EDU", label: "Education" },
  { value: "ENTERTAIN", label: "Entertainment" },
  { value: "EVENT_PLAN", label: "Event planning and service" },
  { value: "FINANCE", label: "Finance and banking" },
  { value: "GROCERY", label: "Food and grocery" },
  { value: "GOVT", label: "Public service" },
  { value: "HOTEL", label: "Hotel and lodging" },
  { value: "HEALTH", label: "Medical and health" },
  { value: "NONPROFIT", label: "Non-profit" },
  { value: "PROF_SERVICES", label: "Professional services" },
  { value: "RETAIL", label: "Shopping and retail" },
  { value: "TRAVEL", label: "Travel and transportation" },
  { value: "RESTAURANT", label: "Restaurant" },
  { value: "OTHER", label: "Other" },
];

type Draft = Record<TextKey, string> & { websites: string[] };

/** Only the keys the customer touched ever go on the wire. */
type ProfilePatch = Partial<Record<TextKey, string>> & { websites?: string[] };

function text(value: string | null | undefined): string {
  return (value ?? "").trim();
}

function sites(value: string[] | null | undefined): string[] {
  return (value ?? []).map((w) => text(w)).filter(Boolean);
}

function sameSites(a: string[], b: string[]): boolean {
  return a.length === b.length && a.every((v, i) => v === b[i]);
}

/** The form always starts from what Meta says it holds, never from local state. */
function seed(profile: LineBusinessProfile): Draft {
  return {
    about: profile.about ?? "",
    description: profile.description ?? "",
    address: profile.address ?? "",
    email: profile.email ?? "",
    vertical: profile.vertical ?? "",
    websites: sites(profile.websites),
  };
}

/** A line Meta has nothing for yet — normal, and an invitation rather than a fault. */
function isBlank(profile: LineBusinessProfile): boolean {
  return TEXT_KEYS.every((k) => !text(profile[k])) && sites(profile.websites).length === 0;
}

/**
 * The touched-keys diff. Whitespace is trimmed on both sides first: Meta trims
 * too, so a stray trailing space is not an edit and must not become a write.
 * A key whose value is now empty IS included — clearing a field is a real edit,
 * and the customer is warned before they commit it.
 */
function patchFor(draft: Draft, stored: LineBusinessProfile): ProfilePatch {
  const patch: ProfilePatch = {};
  for (const key of TEXT_KEYS) {
    const next = draft[key].trim();
    if (next !== text(stored[key])) patch[key] = next;
  }
  const next = sites(draft.websites);
  if (!sameSites(next, sites(stored.websites))) patch.websites = next;
  return patch;
}

/** Fields this save would blank at Meta — worth naming before they press save. */
function clearedBy(patch: ProfilePatch, stored: LineBusinessProfile): string[] {
  const cleared = TEXT_KEYS.filter((k) => patch[k] === "" && text(stored[k]) !== "").map((k) => FIELD_LABEL[k]);
  if (patch.websites?.length === 0 && sites(stored.websites).length > 0) cleared.push(FIELD_LABEL.websites);
  return cleared;
}

/** What Meta stored differently from what was submitted — said quietly, never hidden. */
function adjustedBy(patch: ProfilePatch, stored: LineBusinessProfile): string[] {
  const adjusted = TEXT_KEYS.filter((k) => patch[k] !== undefined && patch[k] !== text(stored[k])).map(
    (k) => FIELD_LABEL[k],
  );
  if (patch.websites && !sameSites(patch.websites, sites(stored.websites))) adjusted.push(FIELD_LABEL.websites);
  return adjusted;
}

/**
 * Can this line have a profile at Meta at all? Without a Meta phone number ID
 * the server answers "This line has no Meta phone number ID yet", and a retired
 * line has nothing left to edit — neither should be offered the editor.
 */
export function lineCanHaveProfile(line: PhoneNumber): boolean {
  return line.deactivated_at === null && !!line.meta_phone_number_id;
}

export function LineProfileModal({
  open,
  line,
  live,
  onClose,
}: {
  open: boolean;
  line: PhoneNumber;
  /** False when the workspace is in demo mode: nothing here reaches Meta. */
  live: boolean;
  onClose: () => void;
}) {
  const verticalListId = useId();
  const clearedNoteId = useId();

  const [status, setStatus] = useState<"loading" | "error" | "ready">("loading");
  const [loadError, setLoadError] = useState<string | null>(null);

  /** The profile Meta last told us it holds — the only thing the diff compares against. */
  const [stored, setStored] = useState<LineBusinessProfile>({});
  const [draft, setDraft] = useState<Draft>(() => seed({}));
  /** A blank profile opens on the invitation; the form is one press away. */
  const [started, setStarted] = useState(false);

  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [saved, setSaved] = useState<{ adjusted: string[] } | null>(null);
  const [pictureBroken, setPictureBroken] = useState(false);

  const load = useCallback(() => {
    setStatus("loading");
    setLoadError(null);
    setSaveError(null);
    setSaved(null);
    setPictureBroken(false);
    api<LineBusinessProfileResponse>(`/v1/phone_numbers/${line.id}/profile`)
      .then((res) => {
        const profile = res.profile ?? {};
        setStored(profile);
        setDraft(seed(profile));
        setStarted(!isBlank(profile));
        setStatus("ready");
      })
      .catch((e) => {
        setLoadError(e instanceof Error ? e.message : "Couldn't load this line's WhatsApp profile.");
        setStatus("error");
      });
  }, [line.id]);

  useEffect(() => {
    if (open) load();
  }, [open, load]);

  /** Any edit invalidates the last save's verdict — it described other text. */
  function edit(patch: Partial<Draft>) {
    setSaved(null);
    setSaveError(null);
    setDraft((d) => ({ ...d, ...patch }));
  }

  const patch = patchFor(draft, stored);
  const dirty = Object.keys(patch).length > 0;
  const cleared = clearedBy(patch, stored);

  async function save(e: React.FormEvent) {
    e.preventDefault();
    if (!dirty) return;
    setSaving(true);
    setSaveError(null);
    setSaved(null);
    try {
      const res = await api<LineBusinessProfileResponse>(`/v1/phone_numbers/${line.id}/profile`, {
        method: "PATCH",
        body: JSON.stringify(patch),
      });
      const profile = res.profile ?? {};
      // Re-seed from Meta's own copy: leaving the customer looking at text Meta
      // didn't store would be a lie the next page load would expose.
      setStored(profile);
      setDraft(seed(profile));
      setStarted(true);
      setPictureBroken(false);
      setSaved({ adjusted: adjustedBy(patch, profile) });
    } catch (err) {
      // Meta's own words, unedited — and the typed values stay put.
      setSaveError(err instanceof Error ? err.message : "Couldn't save this profile.");
    } finally {
      setSaving(false);
    }
  }

  const picture = !pictureBroken ? text(stored.profile_picture_url) : "";

  return (
    <Modal
      open={open}
      onClose={onClose}
      size="lg"
      title="Business profile on WhatsApp"
      description={`What customers see when they tap your business name in a chat on ${line.label}.`}
    >
      {/* The demo path must never present as a real connection. */}
      {!live && (
        <p className="mb-4 rounded-2xl bg-warning-soft px-4 py-3 text-sm leading-relaxed text-warning">
          This workspace is in demo mode, so this profile is kept here and never reaches your WhatsApp Business Account.
          Real customers see nothing from it yet.
        </p>
      )}

      {status === "loading" && <LoadingProfile />}

      {status === "error" && loadError && <ErrorRetry message={loadError} onRetry={load} />}

      {status === "ready" && !started && (
        <EmptyState
          title="No profile on this line yet"
          description="Tap-through on a chat with this number shows a bare profile. Add an about line, say what you do, and give customers a way to reach you outside WhatsApp."
          action={
            <Button variant="primary" onClick={() => setStarted(true)}>
              Add profile details
            </Button>
          }
        />
      )}

      {status === "ready" && started && (
        <form onSubmit={save} className="space-y-5" noValidate>
          <ProfileIdentity line={line} picture={picture} onPictureError={() => setPictureBroken(true)} />

          <Field
            label="About"
            hint="A short line under your business name in the customer's chat — a tagline, not a paragraph."
          >
            <TextInput
              value={draft.about}
              onChange={(e) => edit({ about: e.target.value })}
              autoComplete="off"
              autoFocus
            />
          </Field>

          <Field label="Description" hint="What your business does. Customers read this on your profile page.">
            <TextArea value={draft.description} onChange={(e) => edit({ description: e.target.value })} />
          </Field>

          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Address" hint="Your business address, if you want customers to have it.">
              <TextArea
                value={draft.address}
                onChange={(e) => edit({ address: e.target.value })}
                className="min-h-[72px]"
                autoComplete="street-address"
              />
            </Field>
            <Field label="Contact email" hint="Shown on your profile so customers can reach you off WhatsApp.">
              <TextInput
                type="email"
                value={draft.email}
                onChange={(e) => edit({ email: e.target.value })}
                autoComplete="off"
                spellCheck={false}
              />
            </Field>
          </div>

          <WebsiteRows websites={draft.websites} onChange={(websites) => edit({ websites })} />

          <Field
            label="Business category"
            hint="WhatsApp's own category code, e.g. RETAIL. Meta decides which codes exist and changes the list, so type whatever it accepts — the suggestions are the common ones, not all of them."
          >
            <TextInput
              value={draft.vertical}
              onChange={(e) => edit({ vertical: e.target.value })}
              list={verticalListId}
              autoComplete="off"
              spellCheck={false}
              className="font-mono"
            />
          </Field>
          <datalist id={verticalListId}>
            {COMMON_VERTICALS.map((v) => (
              <option key={v.value} value={v.value}>
                {v.label}
              </option>
            ))}
          </datalist>

          {/* Naming the fields that would be blanked, before they commit it.
              Tied to the save button by aria-describedby, because plain text
              above a button is text a keyboard user tabs straight past. */}
          {cleared.length > 0 && (
            <p id={clearedNoteId} className="rounded-2xl bg-warning-soft px-4 py-3 text-sm leading-relaxed text-warning">
              Saving will clear {listOut(cleared)} from the profile customers see. Everything you left alone stays as it
              is.
            </p>
          )}

          {/* One live region for the whole verdict, so the adjustment note is
              announced with the confirmation rather than after it in silence. */}
          {saved && (
            <div role="status" className="space-y-2">
              <div className="rounded-2xl bg-success-soft px-4 py-3 text-sm leading-relaxed text-success">
                <p className="font-semibold">Profile saved.</p>
                <p className="mt-0.5">
                  {live
                    ? "This is what customers see when they tap your business name in a chat on this line."
                    : "Stored for the demo. Once this workspace is live, this is what customers will see in a chat on this line."}
                </p>
              </div>
              {/* Meta normalises what it stores. Say so rather than let the
                  customer discover it on the next open. */}
              {saved.adjusted.length > 0 && (
                <p className="rounded-2xl bg-info-soft px-4 py-3 text-sm leading-relaxed text-info">
                  WhatsApp stored {listOut(saved.adjusted)} differently from what you typed — it trims, tidies and can
                  turn down a website. The fields above now show what it actually holds.
                </p>
              )}
            </div>
          )}

          {saveError && (
            <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm font-medium leading-relaxed text-danger">
              {saveError}
            </p>
          )}

          <p className="border-t border-line pt-4 text-xs leading-relaxed text-ink-muted">
            This profile belongs to this line only — each of your numbers carries its own. It is separate from the
            auto-reply notes under Automation, which only your AI replies read.
          </p>

          <div className="flex flex-wrap items-center justify-end gap-2">
            {!dirty && !saving && <span className="mr-auto text-xs text-ink-muted">No changes to save.</span>}
            <Button type="button" variant="ghost" onClick={onClose} disabled={saving}>
              Close
            </Button>
            <Button
              type="submit"
              variant="primary"
              loading={saving}
              disabled={!dirty}
              aria-describedby={cleared.length > 0 ? clearedNoteId : undefined}
            >
              Save profile
            </Button>
          </div>
        </form>
      )}
    </Modal>
  );
}

/* ─── the line this profile belongs to, and its picture ─────────────────── */

function ProfileIdentity({
  line,
  picture,
  onPictureError,
}: {
  line: PhoneNumber;
  picture: string;
  onPictureError: () => void;
}) {
  return (
    <div className="flex items-center gap-4 rounded-2xl bg-subtle px-4 py-3">
      {picture ? (
        // Read-only. Changing the picture goes through Meta's resumable upload,
        // which this product doesn't do — so it is shown, never offered.
        // eslint-disable-next-line @next/next/no-img-element
        <img
          src={picture}
          alt={`Current profile picture for ${line.label}`}
          referrerPolicy="no-referrer"
          onError={onPictureError}
          className="size-12 shrink-0 rounded-2xl border border-line object-cover"
        />
      ) : (
        <span aria-hidden className="flex size-12 shrink-0 items-center justify-center rounded-2xl bg-accent-soft">
          <span className="size-3.5 rounded-full bg-accent" />
        </span>
      )}
      <div className="min-w-0">
        <p className="truncate font-semibold text-ink">{line.label}</p>
        <p className="tabular truncate font-mono text-xs text-ink-muted">
          {line.display_phone_number || `ID ${line.meta_phone_number_id}`}
        </p>
      </div>
      {line.default_line && (
        <span className="ml-auto shrink-0">
          <Badge>Default line</Badge>
        </span>
      )}
    </div>
  );
}

/* ─── websites — add and remove rows ────────────────────────────────────── */

/**
 * No hard cap. WhatsApp shows at most two and drops the rest, but that limit is
 * Meta's to enforce and Meta's to change — a third row is allowed, flagged, and
 * the re-read after saving shows exactly what survived.
 */
function WebsiteRows({ websites, onChange }: { websites: string[]; onChange: (next: string[]) => void }) {
  const filled = websites.filter((w) => w.trim()).length;

  return (
    <fieldset>
      <legend className="mb-1.5 text-sm font-semibold text-ink">Websites</legend>
      <p className="mb-3 text-xs leading-relaxed text-ink-muted">
        Links on your profile. WhatsApp shows up to two and may turn down one it doesn&apos;t accept.
      </p>

      {websites.length === 0 ? (
        <p className="rounded-2xl border border-dashed border-line-strong bg-subtle/60 px-4 py-3 text-xs leading-relaxed text-ink-muted">
          No website on this profile.
        </p>
      ) : (
        <ul className="space-y-2">
          {websites.map((site, i) => (
            <li key={i} className="flex flex-wrap items-center gap-2">
              <label className="min-w-0 flex-1 basis-56">
                <span className="readout mb-1 block text-ink-muted">Website {i + 1}</span>
                <TextInput
                  type="url"
                  inputMode="url"
                  value={site}
                  onChange={(e) => onChange(websites.map((w, j) => (j === i ? e.target.value : w)))}
                  autoComplete="off"
                  spellCheck={false}
                />
              </label>
              <button
                type="button"
                onClick={() => onChange(websites.filter((_, j) => j !== i))}
                aria-label={`Remove website ${i + 1}`}
                className="readout mt-5 min-h-[44px] shrink-0 rounded-full px-3 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger"
              >
                Remove
              </button>
            </li>
          ))}
        </ul>
      )}

      <div className="mt-2">
        <Button type="button" variant="ghost" onClick={() => onChange([...websites, ""])}>
          + Add website
        </Button>
      </div>

      {filled > 2 && (
        <p className="mt-2 rounded-2xl bg-warning-soft px-4 py-3 text-xs leading-relaxed text-warning">
          You have {filled} websites listed. WhatsApp keeps two — it decides which, and the rest are dropped when you
          save.
        </p>
      )}
    </fieldset>
  );
}

/* ─── loading ───────────────────────────────────────────────────────────── */

function LoadingProfile() {
  return (
    <div className="space-y-5" role="status" aria-label="Loading this line's WhatsApp profile">
      <Skeleton className="h-[72px] w-full" />
      <div className="space-y-2">
        <Skeleton className="h-4 w-20" />
        <Skeleton className="h-11 w-full" />
      </div>
      <div className="space-y-2">
        <Skeleton className="h-4 w-24" />
        <Skeleton className="h-[88px] w-full" />
      </div>
      <div className="grid gap-4 sm:grid-cols-2">
        {[0, 1].map((i) => (
          <div key={i} className="space-y-2">
            <Skeleton className="h-4 w-24" />
            <Skeleton className="h-[72px] w-full" />
          </div>
        ))}
      </div>
      <div className="flex justify-end">
        <Skeleton className="h-11 w-32" />
      </div>
    </div>
  );
}

/* ─── copy helper ───────────────────────────────────────────────────────── */

function listOut(items: string[]): string {
  if (items.length === 1) return items[0];
  return `${items.slice(0, -1).join(", ")} and ${items[items.length - 1]}`;
}
