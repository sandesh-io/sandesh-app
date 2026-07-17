"use client";

import { useCallback, useEffect, useState } from "react";
import { api } from "@/lib/api";
import { Badge, Button, Card, EmptyState, ErrorRetry, Field, PageHeader, PageSkeleton, Select, TextArea, TextInput } from "@/components/ui";
import { Template, TemplateStatus } from "@/lib/types";

const statusBadge: Record<TemplateStatus, { variant: "success" | "warning" | "danger" | "default"; label: string }> = {
  approved: { variant: "success", label: "Approved" },
  pending: { variant: "warning", label: "In review" },
  rejected: { variant: "danger", label: "Rejected" },
  paused: { variant: "danger", label: "Paused" },
  draft: { variant: "default", label: "Draft" },
};

export default function TemplatesPage() {
  const [templates, setTemplates] = useState<Template[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [showForm, setShowForm] = useState(false);

  const [name, setName] = useState("");
  const [language, setLanguage] = useState("en");
  const [category, setCategory] = useState("MARKETING");
  const [body, setBody] = useState("");
  const [submitting, setSubmitting] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);

  const load = useCallback(() => {
    setError(null);
    api<Template[]>("/v1/message_templates")
      .then(setTemplates)
      .catch((e) => setError(e.message));
  }, []);

  useEffect(() => {
    load();
    const t = setInterval(load, 5000); // pick up review status flips
    return () => clearInterval(t);
  }, [load]);

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    setFormError(null);
    setSubmitting(true);
    try {
      await api<Template>("/v1/message_templates", {
        method: "POST",
        body: JSON.stringify({ name: name.trim().toLowerCase().replace(/\s+/g, "_"), language, category, body }),
      });
      setName("");
      setBody("");
      setShowForm(false);
      load();
    } catch (err) {
      setFormError(err instanceof Error ? err.message : "Could not submit the template.");
    } finally {
      setSubmitting(false);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!templates) return <PageSkeleton />;

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Templates"
        subtitle="Message templates go through Meta review before you can broadcast them."
        action={<Button variant="primary" onClick={() => setShowForm((v) => !v)}>{showForm ? "Close" : "New template"}</Button>}
      />

      {showForm && (
        <Card className="mb-6">
          <form onSubmit={submit} className="space-y-5" noValidate>
            <div className="grid gap-5 sm:grid-cols-3">
              <Field label="Name" hint="Lowercase, underscores — Meta's format.">
                <TextInput value={name} onChange={(e) => setName(e.target.value)} placeholder="spring_sale_2026" required autoFocus />
              </Field>
              <Field label="Language">
                <Select value={language} onChange={(e) => setLanguage(e.target.value)}>
                  <option value="en">English</option>
                  <option value="en_GB">English (UK)</option>
                  <option value="en_AU">English (AU)</option>
                </Select>
              </Field>
              <Field label="Category" hint="Marketing costs more per message than utility.">
                <Select value={category} onChange={(e) => setCategory(e.target.value)}>
                  <option value="MARKETING">Marketing</option>
                  <option value="UTILITY">Utility</option>
                  <option value="AUTHENTICATION">Authentication</option>
                </Select>
              </Field>
            </div>
            <Field label="Body" hint="Use {{1}}, {{2}} for variables. Marketing templates need an opt-out line — e.g. “Reply STOP to opt out.”">
              <TextArea value={body} onChange={(e) => setBody(e.target.value)} placeholder="Hi {{1}}! …" required />
            </Field>
            {formError && <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{formError}</p>}
            <div className="flex gap-3">
              <Button type="submit" variant="primary" loading={submitting} disabled={!name || !body}>Submit for review</Button>
              <Button type="button" variant="ghost" onClick={() => setShowForm(false)}>Cancel</Button>
            </div>
          </form>
        </Card>
      )}

      {templates.length === 0 ? (
        <EmptyState
          title="No templates yet"
          description="Create a template and submit it for Meta review. Approval usually takes minutes."
          action={<Button variant="primary" onClick={() => setShowForm(true)}>New template</Button>}
        />
      ) : (
        <div className="grid gap-4 md:grid-cols-2">
          {templates.map((t) => (
            <Card key={t.id} className="flex flex-col gap-3">
              <div className="flex items-start justify-between gap-3">
                <div>
                  <h2 className="font-mono text-sm font-medium text-ink">{t.name}</h2>
                  <p className="readout mt-1 text-ink-muted">{t.language} · {t.category.toLowerCase()}</p>
                </div>
                <Badge variant={statusBadge[t.status].variant}>{statusBadge[t.status].label}</Badge>
              </div>
              <p className="rounded-2xl bg-subtle px-3.5 py-2.5 text-sm leading-relaxed text-ink-secondary">{t.body}</p>
              {t.status === "rejected" && t.rejected_reason && (
                <p className="text-xs text-danger">Rejected: {t.rejected_reason}</p>
              )}
            </Card>
          ))}
        </div>
      )}
    </div>
  );
}
