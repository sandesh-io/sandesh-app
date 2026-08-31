"use client";

import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { api, getStoredUser } from "@/lib/api";
import { renderTemplate } from "@/lib/format";
import {
  CampaignDraft,
  EMPTY_DRAFT,
  clearCampaignDraft,
  loadCampaignDraft,
  reconcileDraft,
  saveCampaignDraft,
} from "@/lib/campaign-draft";
import { Badge, Button, Card, Field, PageHeader, PageSkeleton, Select, TextInput } from "@/components/ui";
import { PhonePreview, formatUsd } from "@/components/phone-preview";
import { Campaign, CampaignEstimate, Contact, Template } from "@/lib/types";

const STEPS = ["Template", "Audience", "Personalize", "Schedule", "Review"] as const;
type Step = (typeof STEPS)[number];

export default function NewCampaignPage() {
  const router = useRouter();
  const [templates, setTemplates] = useState<Template[] | null>(null);
  const [contacts, setContacts] = useState<Contact[] | null>(null);
  const [businessName, setBusinessName] = useState("Your business");

  const [step, setStep] = useState(0);
  const [name, setName] = useState("");
  const [templateId, setTemplateId] = useState("");
  const [includeTags, setIncludeTags] = useState<string[]>([]);
  const [excludeTags, setExcludeTags] = useState<string[]>([]);
  const [values, setValues] = useState<string[]>([]);
  const [scheduleMode, setScheduleMode] = useState<"now" | "later">("now");
  const [scheduledAt, setScheduledAt] = useState("");

  const [estimate, setEstimate] = useState<CampaignEstimate | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [savingDraft, setSavingDraft] = useState(false);
  const [savedAt, setSavedAt] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);

  // A draft that lives on the server (from "Save draft", or from duplicating a
  // campaign). Distinct from the localStorage autosave below: that one is a
  // per-browser safety net for unsaved work, this one is a record the customer
  // deliberately kept and can come back to from another machine.
  const [serverDraftId, setServerDraftId] = useState<number | null>(null);
  const [loadingDraft, setLoadingDraft] = useState(false);

  const [restored, setRestored] = useState<{ savedAt: number; dropped: string[] } | null>(null);
  const hydratedRef = useRef(false);        // autosave stays off until the draft restore has had its turn
  const fromUrlSegmentRef = useRef(false);
  const fromServerDraftRef = useRef(false);
  const lastTemplateIdRef = useRef("");
  const owner = getStoredUser()?.email ?? "";

  useEffect(() => {
    Promise.all([api<Template[]>("/v1/message_templates"), api<Contact[]>("/v1/contacts")])
      .then(([t, c]) => { setTemplates(t); setContacts(c); })
      .catch((e) => setError(e.message));
    api<{ workspace: { name: string } }>("/v1/auth/me")
      .then((r) => setBusinessName(r.workspace.name))
      .catch(() => {});
  }, []);

  // Prefill the audience from a saved segment carried over from Contacts (?tags=&exclude=),
  // or reopen a saved draft (?draft=<id>).
  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const parse = (key: string) => (params.get(key) ?? "").split(",").map((t) => t.trim()).filter(Boolean);
    const inc = parse("tags");
    const exc = parse("exclude");
    fromUrlSegmentRef.current = inc.length > 0 || exc.length > 0;
    if (inc.length) setIncludeTags(inc);
    if (exc.length) setExcludeTags(exc);

    const draftId = Number(params.get("draft"));
    if (!Number.isFinite(draftId) || draftId <= 0) return;
    fromServerDraftRef.current = true;
    setLoadingDraft(true);
    api<{ campaign: Campaign }>(`/v1/campaigns/${draftId}`)
      .then(({ campaign }) => {
        setServerDraftId(campaign.id);
        setName(campaign.name);
        setTemplateId(String(campaign.message_template_id));
        lastTemplateIdRef.current = String(campaign.message_template_id); // keep the reset effect off the loaded values
        setIncludeTags(campaign.audience_tags ?? []);
        setExcludeTags(campaign.exclude_tags ?? []);
        setValues(campaign.variable_values ?? []);
        if (campaign.scheduled_at) {
          setScheduleMode("later");
          // datetime-local wants a local, second-less string.
          setScheduledAt(new Date(campaign.scheduled_at).toISOString().slice(0, 16));
        }
        setStep(STEPS.length - 1); // a saved draft is here to be reviewed and sent
      })
      .catch((e) => setError(e instanceof Error ? e.message : "Could not open that draft."))
      .finally(() => setLoadingDraft(false));
  }, []);

  const approved = useMemo(() => (templates ?? []).filter((t) => t.status === "approved"), [templates]);
  const template = useMemo(
    () => approved.find((t) => String(t.id) === templateId) ?? null,
    [approved, templateId],
  );

  const tags = useMemo(() => {
    const set = new Set<string>();
    (contacts ?? []).forEach((c) => c.opt_in_status === "opted_in" && c.tags.forEach((t) => set.add(t)));
    return [...set].sort();
  }, [contacts]);

  const previewName = useMemo(
    () => (contacts ?? []).find((c) => c.opt_in_status === "opted_in")?.name ?? "Customer",
    [contacts],
  );

  const applyDraft = useCallback((d: CampaignDraft) => {
    lastTemplateIdRef.current = d.templateId; // keep the variable-reset effect from wiping restored values
    setStep(Math.min(Math.max(d.step, 0), STEPS.length - 1));
    setName(d.name);
    setTemplateId(d.templateId);
    setIncludeTags(d.includeTags);
    setExcludeTags(d.excludeTags);
    setValues(d.values);
    setScheduleMode(d.scheduleMode);
    setScheduledAt(d.scheduledAt);
  }, []);

  // Restore an autosaved draft once we know the current templates + tags to validate it against.
  useEffect(() => {
    if (hydratedRef.current || !templates || !contacts) return;
    hydratedRef.current = true;
    // Arriving with an explicit segment from Contacts means "campaign for these people" — that wins,
    // and so does an explicitly reopened server draft.
    if (fromUrlSegmentRef.current || fromServerDraftRef.current || !owner) return;

    const stored = loadCampaignDraft(owner);
    if (!stored) return;

    const { draft, dropped } = reconcileDraft(stored.draft, {
      approvedTemplateIds: approved.map((t) => String(t.id)),
      availableTags: tags,
      variableCount: approved.find((t) => String(t.id) === stored.draft.templateId)?.variables.length ?? null,
      now: Date.now(),
    });
    applyDraft(draft);
    setRestored({ savedAt: stored.savedAt, dropped });
  }, [templates, contacts, approved, tags, owner, applyDraft]);

  useEffect(() => {
    if (!hydratedRef.current || !owner || fromServerDraftRef.current) return;
    saveCampaignDraft(owner, { step, name, templateId, includeTags, excludeTags, values, scheduleMode, scheduledAt });
  }, [owner, step, name, templateId, includeTags, excludeTags, values, scheduleMode, scheduledAt]);

  function startOver() {
    clearCampaignDraft();
    applyDraft({ ...EMPTY_DRAFT });
    setRestored(null);
  }

  // Live audience + cost estimate — the sticky "sends to N · ~$X" premium signal.
  const fetchEstimate = useCallback(() => {
    if (!templateId) { setEstimate(null); return; }
    api<CampaignEstimate>("/v1/campaigns/estimate", {
      method: "POST",
      body: JSON.stringify({ message_template_id: Number(templateId), audience_tags: includeTags, exclude_tags: excludeTags }),
    }).then(setEstimate).catch(() => setEstimate(null));
  }, [templateId, includeTags, excludeTags]);

  useEffect(() => { fetchEstimate(); }, [fetchEstimate]);

  // Reset variables when the user swaps templates — but not when a draft restore seeds one.
  useEffect(() => {
    if (lastTemplateIdRef.current === templateId) return;
    lastTemplateIdRef.current = templateId;
    setValues(template ? template.variables.map(() => "") : []);
  }, [templateId, template]);

  const preview = template ? renderTemplate(template.body, values, previewName) : "";
  const audienceCount = estimate?.audience_count ?? 0;

  function toggle(list: string[], setList: (v: string[]) => void, tag: string) {
    setList(list.includes(tag) ? list.filter((t) => t !== tag) : [...list, tag]);
  }

  // Slot 1 auto-fills the contact's name — but only when it IS a body slot. A
  // template whose only variable is a link button's suffix has no such
  // fallback, and an empty suffix ships a broken URL (see the API's
  // MessageTemplate#url_variable_index_at).
  const bodyVarCount = useMemo(() => {
    const nums = template ? [...template.body.matchAll(/\{\{(\d+)\}\}/g)].map((m) => Number(m[1])) : [];
    return nums.length ? Math.max(...nums) : 0;
  }, [template]);
  const optionalSlot = bodyVarCount > 0 ? 0 : -1;

  const canNext = [
    Boolean(name.trim() && templateId),                       // Template
    audienceCount > 0,                                        // Audience
    !template || template.variables.every((_, i) => i === optionalSlot || values[i]?.trim()), // Personalize
    scheduleMode === "now" || Boolean(scheduledAt),           // Schedule
    true,                                                     // Review
  ][step];

  function payload() {
    return {
      name,
      message_template_id: Number(templateId),
      audience_tags: includeTags,
      exclude_tags: excludeTags,
      variable_values: values,
    };
  }

  const scheduledIso = () => (scheduleMode === "later" && scheduledAt ? new Date(scheduledAt).toISOString() : null);

  /** Keep the work without sending it. Creates the draft the first time, patches it after. */
  async function saveDraft() {
    setError(null);
    setSavingDraft(true);
    try {
      if (serverDraftId) {
        await api<Campaign>(`/v1/campaigns/${serverDraftId}`, { method: "PATCH", body: JSON.stringify(payload()) });
      } else {
        const created = await api<Campaign>("/v1/campaigns", {
          method: "POST",
          body: JSON.stringify({ ...payload(), draft: true }),
        });
        setServerDraftId(created.id);
        fromServerDraftRef.current = true;
        clearCampaignDraft(); // the browser copy has been promoted to a real one
      }
      setSavedAt(Date.now());
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not save the draft.");
    } finally {
      setSavingDraft(false);
    }
  }

  async function launch() {
    setError(null);
    setSubmitting(true);
    try {
      let campaign: Campaign;
      if (serverDraftId) {
        // Save first, then launch: /launch re-reads the row and deliberately
        // takes no campaign fields of its own, so unsaved edits would be lost.
        await api<Campaign>(`/v1/campaigns/${serverDraftId}`, { method: "PATCH", body: JSON.stringify(payload()) });
        campaign = await api<Campaign>(`/v1/campaigns/${serverDraftId}/launch`, {
          method: "POST",
          body: JSON.stringify({ scheduled_at: scheduledIso() }),
        });
      } else {
        campaign = await api<Campaign>("/v1/campaigns", {
          method: "POST",
          body: JSON.stringify({ ...payload(), scheduled_at: scheduledIso() }),
        });
      }
      clearCampaignDraft();
      router.push(`/campaigns/${campaign.id}`);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not launch the campaign.");
      setSubmitting(false);
    }
  }

  if (error && !templates) return <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{error}</p>;
  if (!templates || !contacts || loadingDraft) return <PageSkeleton />;

  return (
    <div className="animate-fade-in">
      <PageHeader
        title={serverDraftId ? "Edit draft campaign" : "New campaign"}
        subtitle="Broadcast an approved template to an opted-in audience — priced and checked before it sends."
      />

      {restored && <RestoredNotice savedAt={restored.savedAt} dropped={restored.dropped} onStartOver={startOver} />}

      {/* Stepper */}
      <ol className="mb-8 flex flex-wrap items-center gap-2">
        {STEPS.map((s, i) => (
          <li key={s} className="flex items-center gap-2">
            <button
              onClick={() => i <= step && setStep(i)}
              disabled={i > step}
              className={`springy flex items-center gap-2 rounded-full px-3.5 py-1.5 text-sm font-semibold ${
                i === step ? "bg-accent text-white shadow-candy" : i < step ? "bg-accent-soft text-accent-strong" : "bg-subtle text-ink-muted"
              }`}
            >
              <span className={`flex size-5 items-center justify-center rounded-full text-[11px] ${i === step ? "bg-white/25" : i < step ? "bg-accent/15" : "bg-ink/10"}`}>
                {i < step ? "✓" : i + 1}
              </span>
              {s}
            </button>
            {i < STEPS.length - 1 && <span aria-hidden className="text-line-strong">·</span>}
          </li>
        ))}
      </ol>

      <div className="grid gap-6 lg:grid-cols-5">
        <div className="space-y-5 lg:col-span-3">
          <Card className="space-y-5">
            {STEPS[step] === "Template" && (
              <>
                <Field label="Campaign name">
                  <TextInput value={name} onChange={(e) => setName(e.target.value)} placeholder="e.g. Tihar sale announcement" autoFocus />
                </Field>
                <Field label="Template" hint={approved.length === 0 ? "No approved templates yet — create one under Templates first." : "Only Meta-approved templates can open a marketing conversation."}>
                  <Select value={templateId} onChange={(e) => setTemplateId(e.target.value)}>
                    <option value="">Choose an approved template…</option>
                    {approved.map((t) => <option key={t.id} value={t.id}>{t.name} · {t.language} · {t.category.toLowerCase()}</option>)}
                  </Select>
                </Field>
              </>
            )}

            {STEPS[step] === "Audience" && (
              <>
                <Field label="Include contacts tagged" hint="Match ANY selected tag. Leave empty to reach all opted-in contacts. Opted-out contacts are always excluded.">
                  <TagPicker tags={tags} selected={includeTags} onToggle={(t) => toggle(includeTags, setIncludeTags, t)} variant="include" emptyLabel="All opted-in contacts" />
                </Field>
                <Field label="Exclude anyone tagged" hint="Protect your quality rating — skip cold leads, recent recipients, or VIPs you don't want blasted.">
                  <TagPicker tags={tags.filter((t) => !includeTags.includes(t))} selected={excludeTags} onToggle={(t) => toggle(excludeTags, setExcludeTags, t)} variant="exclude" emptyLabel="Exclude nobody" />
                </Field>
                {estimate && (
                  <div className="rounded-2xl bg-subtle px-4 py-3 text-sm">
                    <p className="font-semibold text-ink">{audienceCount} contact{audienceCount === 1 ? "" : "s"} in this audience</p>
                    {estimate.sample.length > 0 && <p className="mt-0.5 text-xs text-ink-muted">e.g. {estimate.sample.join(", ")}{audienceCount > estimate.sample.length ? "…" : ""}</p>}
                  </div>
                )}
              </>
            )}

            {STEPS[step] === "Personalize" && (
              template && template.variables.length > 0 ? (
                <fieldset className="space-y-4">
                  <legend className="text-sm font-semibold text-ink">Template variables</legend>
                  {template.variables.map((label, i) => (
                    <Field
                      key={i}
                      label={i >= bodyVarCount ? `Link ending — ${label}` : `{{${i + 1}}} — ${label}`}
                      hint={i === optionalSlot
                        ? "Leave blank to auto-fill each contact's name."
                        : i >= bodyVarCount
                          ? "Goes on the end of the button's link. Same value for everyone in this campaign — send from the inbox for a per-contact link."
                          : "Required — Meta rejects empty variables."}
                    >
                      <TextInput value={values[i] ?? ""} onChange={(e) => setValues((v) => v.map((x, j) => (j === i ? e.target.value : x)))} />
                    </Field>
                  ))}
                </fieldset>
              ) : (
                <p className="text-sm text-ink-muted">This template has no variables — nothing to personalize. Continue to scheduling.</p>
              )
            )}

            {STEPS[step] === "Schedule" && (
              <fieldset className="space-y-4">
                <legend className="text-sm font-semibold text-ink">When should this send?</legend>
                <div className="grid gap-3 sm:grid-cols-2">
                  {(["now", "later"] as const).map((m) => (
                    <button
                      key={m}
                      onClick={() => setScheduleMode(m)}
                      className={`springy rounded-2xl border-2 px-4 py-3 text-left ${scheduleMode === m ? "border-accent bg-accent-soft" : "border-line hover:border-line-strong"}`}
                    >
                      <p className="font-semibold text-ink">{m === "now" ? "Send now" : "Schedule for later"}</p>
                      <p className="mt-0.5 text-xs text-ink-muted">{m === "now" ? "Starts as soon as you launch." : "Picks a date & time to go out automatically."}</p>
                    </button>
                  ))}
                </div>
                {scheduleMode === "later" && (
                  <Field label="Send at" hint="Your local time.">
                    <TextInput type="datetime-local" value={scheduledAt} onChange={(e) => setScheduledAt(e.target.value)} />
                  </Field>
                )}
              </fieldset>
            )}

            {STEPS[step] === "Review" && (
              <ReviewPanel
                name={name}
                templateName={template?.name ?? "?"}
                category={template?.category}
                audienceCount={audienceCount}
                includeTags={includeTags}
                excludeTags={excludeTags}
                estimate={estimate}
                scheduleLabel={scheduleMode === "now" ? "Immediately on launch" : new Date(scheduledAt).toLocaleString()}
              />
            )}

            {error && <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{error}</p>}

            <div className="flex flex-wrap items-center justify-between gap-3 border-t border-line pt-4">
              <Button variant="ghost" onClick={() => (step === 0 ? router.back() : setStep(step - 1))}>
                {step === 0 ? "Cancel" : "Back"}
              </Button>
              <div className="flex items-center gap-2">
                {savedAt && <span className="readout text-ink-muted">Draft saved {savedAgo(savedAt)}</span>}
                <Button onClick={saveDraft} loading={savingDraft} disabled={!name.trim() || !templateId}>
                  {serverDraftId ? "Save draft" : "Save as draft"}
                </Button>
                {step < STEPS.length - 1 ? (
                  <Button variant="primary" onClick={() => setStep(step + 1)} disabled={!canNext}>Continue</Button>
                ) : (
                  <Button variant="primary" onClick={launch} loading={submitting} disabled={audienceCount === 0}>
                    {scheduleMode === "now" ? `Send to ${audienceCount} now` : `Schedule for ${audienceCount}`}
                  </Button>
                )}
              </div>
            </div>
          </Card>
        </div>

        {/* Persistent right rail — phone preview + running cost */}
        <div className="lg:col-span-2">
          <div className="sticky top-6 space-y-4">
            <Card>
              <PhonePreview businessName={businessName} body={preview || template?.body || ""} category={template?.category} />
            </Card>
            {estimate && (
              <Card className="flex items-center justify-between">
                <div>
                  <p className="readout text-ink-muted">Audience · Est. cost</p>
                  <p className="tabular mt-1 font-[family-name:var(--font-display)] text-2xl font-bold text-ink">
                    {audienceCount} · {formatUsd(estimate.estimated_cost_cents)}
                  </p>
                </div>
                <Badge variant="accent">{(estimate.template_category ?? "marketing").toLowerCase()}</Badge>
              </Card>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}

function savedAgo(ts: number): string {
  const mins = Math.round((Date.now() - ts) / 60_000);
  if (mins < 1) return "just now";
  if (mins < 60) return `${mins} min ago`;
  const hrs = Math.round(mins / 60);
  return hrs < 24 ? `${hrs}h ago` : `${Math.round(hrs / 24)}d ago`;
}

/** Restore is never silent — you should know why the form isn't blank, and be able to undo it. */
function RestoredNotice({ savedAt, dropped, onStartOver }: {
  savedAt: number; dropped: string[]; onStartOver: () => void;
}) {
  return (
    <div role="status" className="mb-6 flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-line bg-subtle px-4 py-3">
      <div className="text-sm">
        <p className="font-semibold text-ink">Draft restored · saved {savedAgo(savedAt)}</p>
        {dropped.length > 0 && (
          <p className="mt-0.5 text-xs text-ink-muted">
            Some choices no longer apply — {dropped.join("; ")}. Take another look before you launch.
          </p>
        )}
      </div>
      <Button variant="ghost" onClick={onStartOver}>Start over</Button>
    </div>
  );
}

function TagPicker({ tags, selected, onToggle, variant, emptyLabel }: {
  tags: string[]; selected: string[]; onToggle: (t: string) => void; variant: "include" | "exclude"; emptyLabel: string;
}) {
  if (tags.length === 0) return <p className="text-sm text-ink-muted">No tags available.</p>;
  return (
    <div className="flex flex-wrap gap-2">
      {selected.length === 0 && <span className="self-center text-xs text-ink-muted">{emptyLabel}</span>}
      {tags.map((t) => {
        const on = selected.includes(t);
        const activeCls = variant === "include" ? "bg-accent text-white border-accent" : "bg-danger text-white border-danger";
        return (
          <button
            key={t}
            onClick={() => onToggle(t)}
            aria-pressed={on}
            className={`springy rounded-full border-2 px-3 py-1.5 text-sm font-medium ${on ? activeCls : "border-line text-ink-secondary hover:border-line-strong"}`}
          >
            {on && variant === "exclude" ? "− " : on ? "✓ " : ""}{t}
          </button>
        );
      })}
    </div>
  );
}

function ReviewPanel({ name, templateName, category, audienceCount, includeTags, excludeTags, estimate, scheduleLabel }: {
  name: string; templateName: string; category?: string; audienceCount: number;
  includeTags: string[]; excludeTags: string[]; estimate: CampaignEstimate | null; scheduleLabel: string;
}) {
  const rows = [
    ["Campaign", name || "—"],
    ["Template", `${templateName}${category ? ` · ${category.toLowerCase()}` : ""}`],
    ["Audience", `${audienceCount} opted-in contact${audienceCount === 1 ? "" : "s"}`],
    ["Include tags", includeTags.length ? includeTags.join(", ") : "all opted-in"],
    ["Exclude tags", excludeTags.length ? excludeTags.join(", ") : "none"],
    ["Estimated cost", estimate ? formatUsd(estimate.estimated_cost_cents) : "—"],
    ["Schedule", scheduleLabel],
  ] as const;

  return (
    <div className="space-y-5">
      <dl className="divide-y divide-line rounded-2xl border border-line">
        {rows.map(([k, v]) => (
          <div key={k} className="flex items-center justify-between gap-4 px-4 py-2.5 text-sm">
            <dt className="text-ink-secondary">{k}</dt>
            <dd className="text-right font-medium text-ink">{v}</dd>
          </div>
        ))}
      </dl>

      {/* Compliance guardrails — enterprise-grade trust signal */}
      <div className="rounded-2xl border border-success/25 bg-success-soft px-4 py-3">
        <p className="readout text-success">Pre-flight checks</p>
        <ul className="mt-2 space-y-1 text-sm text-ink-secondary">
          <li>✓ Only opted-in contacts included — consent on record</li>
          <li>✓ Approved template — Meta won&apos;t reject the send</li>
          <li>✓ Failed messages aren&apos;t charged — you only pay for delivered</li>
          <li>· Marketing cap: a contact receives max ~2 marketing messages/day across all businesses</li>
        </ul>
      </div>
    </div>
  );
}
