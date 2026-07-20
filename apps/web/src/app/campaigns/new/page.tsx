"use client";

import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useState } from "react";
import { api } from "@/lib/api";
import { renderTemplate } from "@/lib/format";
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
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    Promise.all([api<Template[]>("/v1/message_templates"), api<Contact[]>("/v1/contacts")])
      .then(([t, c]) => { setTemplates(t); setContacts(c); })
      .catch((e) => setError(e.message));
    api<{ workspace: { name: string } }>("/v1/auth/me")
      .then((r) => setBusinessName(r.workspace.name))
      .catch(() => {});
  }, []);

  // Prefill the audience from a saved segment carried over from Contacts (?tags=&exclude=).
  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const parse = (key: string) => (params.get(key) ?? "").split(",").map((t) => t.trim()).filter(Boolean);
    const inc = parse("tags");
    const exc = parse("exclude");
    if (inc.length) setIncludeTags(inc);
    if (exc.length) setExcludeTags(exc);
  }, []);

  const approved = useMemo(() => (templates ?? []).filter((t) => t.status === "approved"), [templates]);
  const template = approved.find((t) => String(t.id) === templateId) ?? null;

  const tags = useMemo(() => {
    const set = new Set<string>();
    (contacts ?? []).forEach((c) => c.opt_in_status === "opted_in" && c.tags.forEach((t) => set.add(t)));
    return [...set].sort();
  }, [contacts]);

  const previewName = useMemo(
    () => (contacts ?? []).find((c) => c.opt_in_status === "opted_in")?.name ?? "Customer",
    [contacts],
  );

  // Live audience + cost estimate — the sticky "sends to N · ~$X" premium signal.
  const fetchEstimate = useCallback(() => {
    if (!templateId) { setEstimate(null); return; }
    api<CampaignEstimate>("/v1/campaigns/estimate", {
      method: "POST",
      body: JSON.stringify({ message_template_id: Number(templateId), audience_tags: includeTags, exclude_tags: excludeTags }),
    }).then(setEstimate).catch(() => setEstimate(null));
  }, [templateId, includeTags, excludeTags]);

  useEffect(() => { fetchEstimate(); }, [fetchEstimate]);

  useEffect(() => { if (template) setValues(template.variables.map(() => "")); }, [templateId]); // eslint-disable-line react-hooks/exhaustive-deps

  const preview = template ? renderTemplate(template.body, values, previewName) : "";
  const audienceCount = estimate?.audience_count ?? 0;

  function toggle(list: string[], setList: (v: string[]) => void, tag: string) {
    setList(list.includes(tag) ? list.filter((t) => t !== tag) : [...list, tag]);
  }

  const canNext = [
    Boolean(name.trim() && templateId),                       // Template
    audienceCount > 0,                                        // Audience
    !template || template.variables.slice(1).every((_, i) => values[i + 1]?.trim()), // Personalize
    scheduleMode === "now" || Boolean(scheduledAt),           // Schedule
    true,                                                     // Review
  ][step];

  async function launch() {
    setError(null);
    setSubmitting(true);
    try {
      const campaign = await api<Campaign>("/v1/campaigns", {
        method: "POST",
        body: JSON.stringify({
          name,
          message_template_id: Number(templateId),
          audience_tags: includeTags,
          exclude_tags: excludeTags,
          variable_values: values,
          scheduled_at: scheduleMode === "later" ? new Date(scheduledAt).toISOString() : null,
        }),
      });
      router.push(`/campaigns/${campaign.id}`);
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not launch the campaign.");
      setSubmitting(false);
    }
  }

  if (error && !templates) return <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{error}</p>;
  if (!templates || !contacts) return <PageSkeleton />;

  return (
    <div className="animate-fade-in">
      <PageHeader title="New campaign" subtitle="Broadcast an approved template to an opted-in audience — priced and checked before it sends." />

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
                    <Field key={i} label={`{{${i + 1}}} — ${label}`} hint={i === 0 ? "Leave blank to auto-fill each contact's name." : "Required — Meta rejects empty variables."}>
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

            <div className="flex items-center justify-between gap-3 border-t border-line pt-4">
              <Button variant="ghost" onClick={() => (step === 0 ? router.back() : setStep(step - 1))}>
                {step === 0 ? "Cancel" : "Back"}
              </Button>
              {step < STEPS.length - 1 ? (
                <Button variant="primary" onClick={() => setStep(step + 1)} disabled={!canNext}>Continue</Button>
              ) : (
                <Button variant="primary" onClick={launch} loading={submitting} disabled={audienceCount === 0}>
                  {scheduleMode === "now" ? `Send to ${audienceCount} now` : `Schedule for ${audienceCount}`}
                </Button>
              )}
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
