"use client";

import { useCallback, useEffect, useMemo, useState } from "react";
import { api } from "@/lib/api";
import { PhonePreview } from "@/components/phone-preview";
import { Badge, Button, Card, ConfirmDialog, EmptyState, ErrorRetry, Field, PageHeader, PageSkeleton, Select, TextArea, TextInput } from "@/components/ui";
import { HeaderType, LibraryTemplate, Template, TemplateButton, TemplateCategory, TemplateStatus } from "@/lib/types";

const statusBadge: Record<TemplateStatus, { variant: "success" | "warning" | "danger" | "default"; label: string }> = {
  approved: { variant: "success", label: "Approved" },
  pending: { variant: "warning", label: "In review" },
  rejected: { variant: "danger", label: "Rejected" },
  paused: { variant: "danger", label: "Paused" },
  draft: { variant: "default", label: "Draft" },
};

// Mirrors MessageTemplate::EDITABLE_STATUSES / DELETABLE_STATUSES. Approved is
// in neither: Meta caps approved edits at one a day, and deleting an approved
// template locks its name up there for 30 days. Pending is mid-review and
// locked by Meta itself.
const EDITABLE: TemplateStatus[] = ["draft", "rejected", "paused"];
const DELETABLE: TemplateStatus[] = ["draft", "rejected"];

const CATEGORY_INFO: Record<TemplateCategory, { rule: string; example: string }> = {
  MARKETING: { rule: "Promotions, offers, announcements", example: "Sale is live · new arrivals · abandoned cart" },
  UTILITY: { rule: "Transaction updates tied to an order/account", example: "Order confirmed · shipped · appointment reminder" },
  AUTHENTICATION: { rule: "One-time passcodes only", example: "Login OTP · verification code" },
};

const LIMITS = { body: 1024, footer: 60, header: 60, button: 25 };

// WhatsApp allows a link button to end in ONE variable and nothing else: the
// domain and path are fixed at approval, only the tail varies per send.
const DYNAMIC_URL = /\{\{1\}\}$/;
const isDynamicUrl = (b: TemplateButton) => b.type === "url" && DYNAMIC_URL.test((b.url ?? "").trim());

interface Draft {
  name: string; language: string; category: TemplateCategory;
  header_type: HeaderType; header_text: string; footer_text: string;
  body: string; variables: string[]; sample_values: string[]; buttons: TemplateButton[];
}

const EMPTY: Draft = {
  name: "", language: "en", category: "MARKETING",
  header_type: "none", header_text: "", footer_text: "",
  body: "", variables: [], sample_values: [], buttons: [],
};

export default function TemplatesPage() {
  const [templates, setTemplates] = useState<Template[] | null>(null);
  const [library, setLibrary] = useState<LibraryTemplate[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [statusFilter, setStatusFilter] = useState("");
  const [categoryFilter, setCategoryFilter] = useState("");
  const [query, setQuery] = useState("");

  const [building, setBuilding] = useState(false);
  const [draft, setDraft] = useState<Draft>(EMPTY);
  // The row being edited, or null when the builder is composing a new template.
  const [editing, setEditing] = useState<Template | null>(null);
  const [businessName, setBusinessName] = useState("Your business");
  const [deleting, setDeleting] = useState<Template | null>(null);
  const [deleteBusy, setDeleteBusy] = useState(false);
  const [deleteError, setDeleteError] = useState<string | null>(null);

  const [syncing, setSyncing] = useState(false);
  const [syncResult, setSyncResult] = useState<{ created: number; updated: number; skipped: string[] } | null>(null);
  const [syncError, setSyncError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    const params = new URLSearchParams();
    if (statusFilter) params.set("status", statusFilter);
    if (categoryFilter) params.set("category", categoryFilter);
    if (query) params.set("q", query);
    api<Template[]>(`/v1/message_templates?${params}`).then(setTemplates).catch((e) => setError(e.message));
  }, [statusFilter, categoryFilter, query]);

  useEffect(() => {
    const t = setTimeout(load, query ? 300 : 0); // debounce search
    return () => clearTimeout(t);
  }, [load, query]);

  useEffect(() => {
    api<LibraryTemplate[]>("/v1/message_templates/library").then(setLibrary).catch(() => {});
    api<{ workspace: { name: string } }>("/v1/auth/me").then((r) => setBusinessName(r.workspace.name)).catch(() => {});
    const t = setInterval(load, 6000); // pick up review status flips
    return () => clearInterval(t);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps

  function startBlank() { setEditing(null); setDraft(EMPTY); setBuilding(true); }
  function useLibrary(l: LibraryTemplate) {
    setEditing(null);
    setDraft({
      name: l.key, language: "en", category: l.category,
      header_type: l.header_type, header_text: l.header_text ?? "", footer_text: l.footer_text ?? "",
      body: l.body, variables: l.variables, sample_values: l.sample_values, buttons: l.buttons,
    });
    setBuilding(true);
  }

  function startEdit(t: Template) {
    setEditing(t);
    setDraft({
      name: t.name, language: t.language, category: t.category,
      header_type: t.header_type, header_text: t.header_text ?? "", footer_text: t.footer_text ?? "",
      body: t.body, variables: t.variables, sample_values: t.sample_values, buttons: t.buttons,
    });
    setBuilding(true);
  }

  async function confirmDelete() {
    if (!deleting) return;
    setDeleteBusy(true);
    setDeleteError(null);
    try {
      await api(`/v1/message_templates/${deleting.id}`, { method: "DELETE" });
      setDeleting(null);
      load();
    } catch (e) {
      setDeleteError(e instanceof Error ? e.message : "Could not delete the template.");
    } finally {
      setDeleteBusy(false);
    }
  }

  async function syncFromMeta() {
    setSyncing(true);
    setSyncError(null);
    setSyncResult(null);
    try {
      const r = await api<{ created: number; updated: number; skipped: string[] }>("/v1/message_templates/sync", { method: "POST" });
      setSyncResult(r);
      load();
    } catch (e) {
      setSyncError(e instanceof Error ? e.message : "Sync failed.");
    } finally {
      setSyncing(false);
    }
  }

  async function duplicate(id: number) {
    try {
      await api(`/v1/message_templates/${id}/duplicate`, { method: "POST" });
      load();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Action failed.");
    }
  }

  if (error && !templates) return <ErrorRetry message={error} onRetry={load} />;
  if (!templates) return <PageSkeleton />;

  if (building) {
    return <Builder draft={draft} setDraft={setDraft} editing={editing} businessName={businessName} onClose={() => setBuilding(false)} onSaved={() => { setBuilding(false); load(); }} />;
  }

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Templates"
        subtitle="Build, preview, and submit the approved messages Meta requires for marketing."
        action={
          <div className="flex items-center gap-2">
            <Button onClick={syncFromMeta} loading={syncing}>Sync from Meta</Button>
            <Button variant="primary" onClick={startBlank}>New template</Button>
          </div>
        }
      />

      {syncResult && (
        <div className="mb-5 rounded-2xl bg-success-soft px-4 py-3 text-sm text-success" role="status">
          Sync complete — {syncResult.created} imported, {syncResult.updated} updated.
          {syncResult.skipped.length > 0 && (
            <ul className="mt-1.5 space-y-0.5 text-xs text-ink-muted">
              {syncResult.skipped.map((s, i) => (
                <li key={i}>Skipped {s}</li>
              ))}
            </ul>
          )}
        </div>
      )}
      {syncError && (
        <p role="alert" className="mb-5 rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">
          {syncError}
        </p>
      )}

      {/* Starter gallery — one-click to a working template */}
      {library.length > 0 && (
        <section className="mb-8">
          <h2 className="mb-3 text-lg text-ink">Start from a proven template</h2>
          <div className="flex gap-3 overflow-x-auto pb-2">
            {library.map((l) => (
              <button
                key={l.key}
                onClick={() => useLibrary(l)}
                className="springy w-56 shrink-0 rounded-3xl border border-line bg-card p-4 text-left shadow-candy hover:border-accent"
              >
                <Badge variant={l.category === "MARKETING" ? "accent" : l.category === "UTILITY" ? "info" : "warning"}>{l.use_case}</Badge>
                <p className="mt-2 font-semibold text-ink">{l.title}</p>
                <p className="mt-1 line-clamp-2 text-xs text-ink-muted">{l.body}</p>
              </button>
            ))}
          </div>
        </section>
      )}

      {/* Filters */}
      <div className="mb-5 flex flex-wrap items-center gap-2">
        <TextInput value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search templates…" className="max-w-xs" aria-label="Search" />
        <Select value={statusFilter} onChange={(e) => setStatusFilter(e.target.value)} aria-label="Status" className="max-w-[160px]">
          <option value="">All statuses</option>
          {Object.entries(statusBadge).map(([k, v]) => <option key={k} value={k}>{v.label}</option>)}
        </Select>
        <Select value={categoryFilter} onChange={(e) => setCategoryFilter(e.target.value)} aria-label="Category" className="max-w-[160px]">
          <option value="">All categories</option>
          <option value="MARKETING">Marketing</option>
          <option value="UTILITY">Utility</option>
          <option value="AUTHENTICATION">Authentication</option>
        </Select>
      </div>

      {templates.length === 0 ? (
        <EmptyState
          title="No templates match"
          description="Create a template from scratch or start from one of the proven templates above. Approval usually takes minutes."
          action={<Button variant="primary" onClick={startBlank}>New template</Button>}
        />
      ) : (
        <div className="grid gap-4 md:grid-cols-2">
          {templates.map((t) => (
            <Card key={t.id} className="flex flex-col gap-3">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <h3 className="truncate font-mono text-sm font-semibold text-ink">{t.name}</h3>
                  <p className="readout mt-1 text-ink-muted">{t.language} · {t.category.toLowerCase()}</p>
                  {t.meta_template_id && <p className="tabular mt-0.5 truncate font-mono text-[11px] text-ink-muted">Meta ID {t.meta_template_id}</p>}
                </div>
                <div className="flex shrink-0 items-center gap-1.5">
                  {t.status === "approved" && t.quality_rating !== "UNKNOWN" && (
                    <Badge variant={t.quality_rating === "GREEN" ? "success" : t.quality_rating === "YELLOW" ? "warning" : "danger"}>● {t.quality_rating}</Badge>
                  )}
                  <Badge variant={statusBadge[t.status].variant}>{statusBadge[t.status].label}</Badge>
                </div>
              </div>
              {(t.header_type === "text" && t.header_text) && <p className="text-sm font-semibold text-ink">{t.header_text}</p>}
              <p className="rounded-2xl bg-subtle px-3.5 py-2.5 text-sm leading-relaxed text-ink-secondary">{t.body}</p>
              {t.footer_text && <p className="text-xs text-ink-muted">{t.footer_text}</p>}
              {t.buttons.length > 0 && (
                <div className="flex flex-wrap gap-1.5">
                  {t.buttons.map((b, i) => <span key={i} className="rounded-full bg-accent-soft px-2.5 py-1 text-xs font-medium text-accent-strong">{b.text}</span>)}
                </div>
              )}
              {t.status === "rejected" && t.rejected_reason && <p className="text-xs text-danger">Rejected: {t.rejected_reason}</p>}
              {t.status === "paused" && t.rejected_reason && (
                <p className="text-xs text-danger">
                  Paused by WhatsApp Business Platform: {t.rejected_reason}{" "}
                  <span className="font-normal text-ink-muted">Use Sync from Meta to pick up the latest status.</span>
                </p>
              )}
              <div className="mt-auto flex flex-wrap gap-1 border-t border-line pt-3">
                {EDITABLE.includes(t.status) && <Button onClick={() => startEdit(t)}>Edit &amp; resubmit</Button>}
                <Button variant="ghost" onClick={() => duplicate(t.id)}>Duplicate</Button>
                {DELETABLE.includes(t.status) && (
                  <Button variant="ghost" className="ml-auto text-danger" onClick={() => { setDeleteError(null); setDeleting(t); }}>Delete</Button>
                )}
              </div>
            </Card>
          ))}
        </div>
      )}

      <ConfirmDialog
        open={deleting !== null}
        onClose={() => setDeleting(null)}
        onConfirm={confirmDelete}
        loading={deleteBusy}
        title={`Delete “${deleting?.name ?? ""}”?`}
        confirmLabel="Delete template"
        message={
          <>
            <p>
              {deleting?.meta_template_id
                ? "This removes the template from your WhatsApp Business Account as well as from Sandesh. The name becomes free to use again."
                : "This template was never sent to WhatsApp, so it only exists here. Deleting it is immediate."}
            </p>
            {deleteError && <p role="alert" className="mt-3 rounded-2xl bg-danger-soft px-3 py-2 text-danger">{deleteError}</p>}
          </>
        }
      />
    </div>
  );
}

// ── Two-pane builder ─────────────────────────────────────────────────────────

function Builder({ draft, setDraft, editing, businessName, onClose, onSaved }: {
  draft: Draft; setDraft: (d: Draft) => void; editing: Template | null;
  businessName: string; onClose: () => void; onSaved: () => void;
}) {
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const bodyVarCount = useMemo(() => {
    const nums = [...draft.body.matchAll(/\{\{(\d+)\}\}/g)].map((m) => Number(m[1]));
    return nums.length ? Math.max(...nums) : 0;
  }, [draft.body]);

  // A link button can end in one variable — WhatsApp locks the rest of the URL
  // at approval. Inside the button that variable is always {{1}}, so the value
  // it draws from is positional: link buttons take the slots after the body's,
  // in button order (mirrors MessageTemplate#url_variable_index_at).
  const linkButtons = useMemo(() => draft.buttons.filter(isDynamicUrl), [draft.buttons]);
  const varCount = bodyVarCount + linkButtons.length;
  const slotLabel = (i: number) =>
    i >= bodyVarCount ? `${linkButtons[i - bodyVarCount]?.text || "Link"} suffix` : `Variable ${i + 1}`;

  // keep variables + sample arrays sized to the body's placeholders + link suffixes
  useEffect(() => {
    setDraft({
      ...draft,
      variables: Array.from({ length: varCount }, (_, i) => draft.variables[i] ?? slotLabel(i)),
      sample_values: Array.from({ length: varCount }, (_, i) => draft.sample_values[i] ?? ""),
    });
  }, [varCount]); // eslint-disable-line react-hooks/exhaustive-deps

  const set = <K extends keyof Draft>(k: K, v: Draft[K]) => setDraft({ ...draft, [k]: v });
  const preview = draft.body.replace(/\{\{(\d+)\}\}/g, (_, n) => draft.sample_values[Number(n) - 1] || `{{${n}}}`);
  const headerPreview = draft.header_type === "text" ? draft.header_text.replace(/\{\{(\d+)\}\}/g, (_, n) => draft.sample_values[Number(n) - 1] || `{{${n}}}`) : draft.header_text;

  const needsOptOut = draft.category === "MARKETING"
    && !/stop|unsubscribe|opt.?out/i.test(draft.body)
    && !/stop|unsubscribe|opt.?out/i.test(draft.footer_text)
    && !draft.buttons.some((b) => b.type === "quick_reply" && /stop|unsubscribe/i.test(b.text));
  const missingSamples = draft.sample_values.some((s) => !s.trim());
  // Same rules the API enforces (MessageTemplate#url_button_variables_are_valid).
  const urlErrors = draft.buttons.map((b) => {
    if (b.type !== "url") return null;
    const url = (b.url ?? "").trim();
    if (!url) return null;
    const found = [...url.matchAll(/\{\{(\d+)\}\}/g)].map((m) => m[1]);
    if (found.length === 0) return null;
    if (found.length > 1) return "A link can take only one variable.";
    if (found[0] !== "1") return "The link variable is always {{1}} — WhatsApp numbers each button on its own.";
    if (!DYNAMIC_URL.test(url)) return "{{1}} has to be the very end of the link — WhatsApp locks everything before it at approval.";
    if (!/^https?:\/\/[^\s{}]+/.test(url.replace(DYNAMIC_URL, ""))) return "Add the fixed part of the link before {{1}} — e.g. https://shop.example.com/track/{{1}}";
    return null;
  });
  const urlVarInvalid = urlErrors.some(Boolean);
  const overLimit = draft.body.length > LIMITS.body || draft.footer_text.length > LIMITS.footer || draft.header_text.length > LIMITS.header;
  // Meta writes every word of an authentication template and takes exactly one
  // thing from us: the passcode, as {{1}}. Without it the template is approved
  // and unsendable, so the API refuses it — say so here rather than there.
  const isAuth = draft.category === "AUTHENTICATION";
  const missingCodeSlot = isAuth && !/\{\{1\}\}/.test(draft.body);
  // Media headers need the sample file uploaded through Meta's resumable upload
  // API, which Sandesh does not do yet — the API records the same refusal.
  const mediaHeader = ["image", "video", "document"].includes(draft.header_type);
  const canSubmit = Boolean(draft.name.trim() && draft.body.trim()) && !missingSamples && !overLimit && !missingCodeSlot && !mediaHeader && !urlVarInvalid;

  // Meta fixes a template's name and language when it first accepts it, so an
  // edit can change everything except those two. A draft that never reached
  // Meta is still ours to rename.
  const nameLocked = Boolean(editing?.meta_template_id);

  async function submit() {
    setError(null);
    setSubmitting(true);
    try {
      const payload = {
        ...draft,
        name: draft.name.trim().toLowerCase().replace(/\s+/g, "_"),
        buttons: draft.buttons,
      };
      if (editing) {
        await api<Template>(`/v1/message_templates/${editing.id}/resubmit`, { method: "POST", body: JSON.stringify(payload) });
      } else {
        await api<Template>("/v1/message_templates", { method: "POST", body: JSON.stringify(payload) });
      }
      onSaved();
    } catch (err) {
      setError(err instanceof Error ? err.message : "Could not submit the template.");
    } finally {
      setSubmitting(false);
    }
  }

  function addButton(type: TemplateButton["type"]) {
    if (draft.buttons.length >= 10) return;
    set("buttons", [...draft.buttons, { type, text: type === "quick_reply" ? "Stop promotions" : type === "url" ? "Visit website" : "Call us" }]);
  }

  return (
    <div className="animate-fade-in">
      <PageHeader
        title={editing ? "Edit template" : "New template"}
        subtitle={editing
          ? "Fix the copy and send it back to Meta — the verdict lands here once review finishes."
          : "Compose the components, add sample values, and submit for Meta review."}
      />

      {editing?.rejected_reason && (
        <div className="mb-6 rounded-2xl border border-danger/30 bg-danger-soft px-4 py-3">
          <p className="readout text-danger">{editing.status === "paused" ? "Why WhatsApp paused this" : "Why Meta rejected this"}</p>
          <p className="mt-1 text-sm text-ink-secondary">{editing.rejected_reason}</p>
        </div>
      )}

      <div className="grid gap-6 lg:grid-cols-5">
        <div className="space-y-5 lg:col-span-3">
          {/* Basics */}
          <Card className="space-y-5">
            <div className="grid gap-5 sm:grid-cols-3">
              <Field label="Name" hint={nameLocked ? "Fixed by WhatsApp — duplicate to publish under a new name." : "Lowercase_snake."}>
                <TextInput value={draft.name} onChange={(e) => set("name", e.target.value)} placeholder="spring_sale_2026" autoFocus={!nameLocked} disabled={nameLocked} />
              </Field>
              <Field label="Language" hint={nameLocked ? "Fixed by WhatsApp." : undefined}>
                <Select value={draft.language} onChange={(e) => set("language", e.target.value)} disabled={nameLocked}>
                  <option value="en">English</option><option value="en_GB">English (UK)</option><option value="en_AU">English (AU)</option><option value="ne">Nepali</option>
                </Select>
              </Field>
              <div />
            </div>
            <div>
              <p className="mb-1.5 text-sm font-semibold text-ink">Category</p>
              <div className="grid gap-2 sm:grid-cols-3">
                {(Object.keys(CATEGORY_INFO) as TemplateCategory[]).map((cat) => (
                  <button key={cat} onClick={() => set("category", cat)} className={`springy rounded-2xl border-2 p-3 text-left ${draft.category === cat ? "border-accent bg-accent-soft" : "border-line hover:border-line-strong"}`}>
                    <p className="text-sm font-semibold text-ink">{cat[0] + cat.slice(1).toLowerCase()}</p>
                    <p className="mt-0.5 text-[11px] leading-tight text-ink-muted">{CATEGORY_INFO[cat].rule}</p>
                  </button>
                ))}
              </div>
              <p className="mt-1.5 text-xs text-ink-muted">{CATEGORY_INFO[draft.category].example}</p>
            </div>
          </Card>

          {/* Header */}
          <Card className="space-y-4">
            <p className="text-sm font-semibold text-ink">Header <span className="font-normal text-ink-muted">· optional</span></p>
            <Select value={draft.header_type} onChange={(e) => set("header_type", e.target.value as HeaderType)}>
              <option value="none">No header</option><option value="text">Text</option><option value="image">Image</option><option value="video">Video</option><option value="document">Document</option>
            </Select>
            {draft.header_type === "text" && (
              <Field label="Header text" hint={<Meter n={draft.header_text.length} max={LIMITS.header} />}>
                <TextInput value={draft.header_text} onChange={(e) => set("header_text", e.target.value)} placeholder="Order confirmed 🎉" />
              </Field>
            )}
          </Card>

          {/* Body + variables */}
          <Card className="space-y-4">
            <Field label="Body" hint={<Meter n={draft.body.length} max={LIMITS.body} />}>
              <TextArea value={draft.body} onChange={(e) => set("body", e.target.value)} placeholder="Hi {{1}}, your order {{2}} ships on {{3}}." className="min-h-[120px]" />
            </Field>
            <p className="text-xs text-ink-muted">Use <code className="rounded bg-subtle px-1">{"{{1}}"}</code>, <code className="rounded bg-subtle px-1">{"{{2}}"}</code> for variables. WhatsApp formatting: <code className="rounded bg-subtle px-1">*bold*</code> <code className="rounded bg-subtle px-1">_italic_</code>.</p>
            {varCount > 0 && (
              <div className="rounded-2xl border border-line">
                <p className="border-b border-line px-3 py-2 text-xs font-semibold text-ink">Sample values <span className="font-normal text-ink-muted">— Meta requires an example for each variable, link endings included</span></p>
                {Array.from({ length: varCount }, (_, i) => (
                  <div key={i} className="flex items-center gap-3 px-3 py-2">
                    <span className="w-10 shrink-0 font-mono text-xs text-accent-strong">{i >= bodyVarCount ? "link" : `{{${i + 1}}}`}</span>
                    <TextInput value={draft.variables[i] ?? ""} onChange={(e) => set("variables", draft.variables.map((x, j) => (j === i ? e.target.value : x)))} placeholder={`Label ${i + 1}`} className="max-w-[140px]" aria-label={`Variable ${i + 1} label`} />
                    <TextInput value={draft.sample_values[i] ?? ""} onChange={(e) => set("sample_values", draft.sample_values.map((x, j) => (j === i ? e.target.value : x)))} placeholder="Sample value" aria-label={`Variable ${i + 1} sample`} />
                  </div>
                ))}
              </div>
            )}
          </Card>

          {/* Footer */}
          <Card>
            <Field label="Footer" hint={<Meter n={draft.footer_text.length} max={LIMITS.footer} />}>
              <TextInput value={draft.footer_text} onChange={(e) => set("footer_text", e.target.value)} placeholder="Reply STOP to opt out" />
            </Field>
          </Card>

          {/* Buttons */}
          <Card className="space-y-3">
            <div className="flex items-center justify-between">
              <p className="text-sm font-semibold text-ink">Buttons <span className="font-normal text-ink-muted">· optional, up to 10</span></p>
              <div className="flex gap-1">
                <Button variant="ghost" onClick={() => addButton("quick_reply")}>+ Reply</Button>
                <Button variant="ghost" onClick={() => addButton("url")}>+ Link</Button>
                <Button variant="ghost" onClick={() => addButton("phone")}>+ Call</Button>
              </div>
            </div>
            {draft.buttons.map((b, i) => (
              <div key={i} className="flex flex-wrap items-center gap-2 rounded-2xl bg-subtle px-3 py-2">
                <Badge variant="default">{b.type === "quick_reply" ? "Reply" : b.type === "url" ? "Link" : "Call"}</Badge>
                <TextInput value={b.text} onChange={(e) => set("buttons", draft.buttons.map((x, j) => (j === i ? { ...x, text: e.target.value } : x)))} placeholder="Label" className="max-w-[140px]" aria-label={`Button ${i + 1} label`} />
                {b.type === "url" && (
                  <>
                    <TextInput value={b.url ?? ""} onChange={(e) => set("buttons", draft.buttons.map((x, j) => (j === i ? { ...x, url: e.target.value } : x)))} placeholder="https://…" className="flex-1" aria-label="URL" />
                    <button
                      type="button"
                      aria-pressed={isDynamicUrl(b)}
                      onClick={() => set("buttons", draft.buttons.map((x, j) => {
                        if (j !== i) return x;
                        const url = (x.url ?? "").trim();
                        return { ...x, url: DYNAMIC_URL.test(url) ? url.replace(DYNAMIC_URL, "") : `${url}{{1}}` };
                      }))}
                      className={`readout shrink-0 rounded-full border px-2 py-1 ${isDynamicUrl(b) ? "border-accent bg-accent-soft text-accent-strong" : "border-line text-ink-muted hover:text-ink"}`}
                    >
                      {"{{1}}"} ending
                    </button>
                  </>
                )}
                {b.type === "phone" && <TextInput value={b.phone ?? ""} onChange={(e) => set("buttons", draft.buttons.map((x, j) => (j === i ? { ...x, phone: e.target.value } : x)))} placeholder="+61…" className="flex-1" aria-label="Phone" />}
                <button onClick={() => set("buttons", draft.buttons.filter((_, j) => j !== i))} className="readout rounded-full px-2 text-ink-muted hover:text-danger" aria-label={`Remove button ${i + 1}`}>Remove</button>
                {urlErrors[i]
                  ? <p role="alert" className="basis-full text-xs text-danger">{urlErrors[i]}</p>
                  : isDynamicUrl(b) && <p className="basis-full text-xs text-ink-muted">Everything before {"{{1}}"} is locked once WhatsApp approves this template — only the ending changes. Fill it per campaign, or per contact when you send from the inbox.</p>}
              </div>
            ))}
          </Card>

          {/* Guardrails */}
          {(needsOptOut || missingSamples || missingCodeSlot || mediaHeader || isAuth || urlVarInvalid) && (
            <div className="rounded-2xl border border-warning/30 bg-warning-soft px-4 py-3">
              <p className="readout text-warning">Before you submit</p>
              <ul className="mt-1.5 space-y-1 text-sm text-ink-secondary">
                {needsOptOut && <li>· Marketing templates need an opt-out — add “Reply STOP to opt out” to the footer, or a Stop reply button</li>}
                {missingSamples && <li>· Every variable needs a sample value — Meta rejects templates without examples</li>}
                {missingCodeSlot && <li>· Authentication templates need the passcode as {"{{1}}"} in the body — e.g. “{"{{1}}"} is your verification code”</li>}
                {isAuth && !missingCodeSlot && <li>· WhatsApp writes the wording of authentication templates itself — your header, footer and buttons aren’t sent, and recipients get a Copy code button</li>}
                {urlVarInvalid && <li>· A link button’s variable has to be a single {"{{1}}"} at the very end of the URL — WhatsApp fixes the rest of the link at approval</li>}
                {mediaHeader && <li>· Image, video and document headers have to be created in WhatsApp Manager, then pulled in with “Sync from Meta” — the sample file can’t be uploaded from here yet</li>}
              </ul>
            </div>
          )}
          {error && <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{error}</p>}

          <div className="flex items-center justify-between border-t border-line pt-4">
            <Button variant="ghost" onClick={onClose}>Cancel</Button>
            <Button variant="primary" onClick={submit} loading={submitting} disabled={!canSubmit}>
              {editing ? "Save & resubmit" : "Submit for review"}
            </Button>
          </div>
        </div>

        <div className="lg:col-span-2">
          <div className="sticky top-6">
            <Card>
              <PhonePreview
                businessName={businessName}
                body={preview}
                category={draft.category}
                headerType={draft.header_type}
                headerText={headerPreview}
                footerText={draft.footer_text}
                buttons={draft.buttons}
              />
            </Card>
          </div>
        </div>
      </div>
    </div>
  );
}

function Meter({ n, max }: { n: number; max: number }) {
  return <span className={`tabular font-mono text-[11px] ${n > max ? "text-danger" : "text-ink-muted"}`}>{n}/{max}</span>;
}
