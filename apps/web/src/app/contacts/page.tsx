"use client";

import Link from "next/link";
import { useCallback, useEffect, useState } from "react";
import { api } from "@/lib/api";
import { Badge, Button, Card, EmptyState, ErrorRetry, Field, PageHeader, PageSkeleton, TextArea, TextInput } from "@/components/ui";
import { Contact, OptInStatus } from "@/lib/types";

const optInBadge: Record<OptInStatus, { variant: "success" | "danger" | "warning"; label: string }> = {
  opted_in: { variant: "success", label: "Opted in" },
  opted_out: { variant: "danger", label: "Opted out" },
  unknown: { variant: "warning", label: "No consent" },
};

interface ImportResult {
  created: number;
  skipped: { row: number; wa_id: string; reason: string }[];
}

export default function ContactsPage() {
  const [contacts, setContacts] = useState<Contact[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [panel, setPanel] = useState<"none" | "add" | "import">("none");

  // add form
  const [name, setName] = useState("");
  const [waId, setWaId] = useState("");
  const [tags, setTags] = useState("");
  const [consent, setConsent] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);

  // import form
  const [csv, setCsv] = useState("");
  const [importSource, setImportSource] = useState("");
  const [importConsent, setImportConsent] = useState(false);
  const [importing, setImporting] = useState(false);
  const [importError, setImportError] = useState<string | null>(null);
  const [importResult, setImportResult] = useState<ImportResult | null>(null);

  // opt-in confirmation
  const [optInTarget, setOptInTarget] = useState<Contact | null>(null);
  const [optInSource, setOptInSource] = useState("");
  const [optInBusy, setOptInBusy] = useState(false);

  const load = useCallback(() => {
    setError(null);
    api<Contact[]>("/v1/contacts")
      .then(setContacts)
      .catch((e) => setError(e.message));
  }, []);

  useEffect(load, [load]);

  async function submitAdd(e: React.FormEvent) {
    e.preventDefault();
    setFormError(null);
    setSubmitting(true);
    try {
      await api<Contact>("/v1/contacts", {
        method: "POST",
        body: JSON.stringify({
          name,
          wa_id: waId.replace(/[^\d]/g, ""),
          consent,
          opt_in_source: consent ? "manual_entry" : undefined,
          tags: tags.split(",").map((t) => t.trim()).filter(Boolean),
        }),
      });
      setName(""); setWaId(""); setTags(""); setConsent(false); setPanel("none");
      load();
    } catch (err) {
      setFormError(err instanceof Error ? err.message : "Could not add the contact.");
    } finally {
      setSubmitting(false);
    }
  }

  async function submitImport(e: React.FormEvent) {
    e.preventDefault();
    setImportError(null);
    setImportResult(null);
    setImporting(true);
    try {
      const result = await api<ImportResult>("/v1/contacts/import", {
        method: "POST",
        body: JSON.stringify({ csv, consent: importConsent, opt_in_source: importSource || undefined }),
      });
      setImportResult(result);
      setCsv("");
      load();
    } catch (err) {
      setImportError(err instanceof Error ? err.message : "Import failed.");
    } finally {
      setImporting(false);
    }
  }

  function onCsvFile(file: File | undefined) {
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => setCsv(String(reader.result ?? ""));
    reader.readAsText(file);
  }

  async function confirmOptIn() {
    if (!optInTarget || !optInSource.trim()) return;
    setOptInBusy(true);
    try {
      await api(`/v1/contacts/${optInTarget.id}/opt_in`, { method: "PATCH", body: JSON.stringify({ source: optInSource.trim() }) });
      setOptInTarget(null);
      setOptInSource("");
      load();
    } finally {
      setOptInBusy(false);
    }
  }

  async function optOut(contact: Contact) {
    await api(`/v1/contacts/${contact.id}/opt_out`, { method: "PATCH" });
    load();
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!contacts) return <PageSkeleton />;

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Contacts"
        subtitle="Only opted-in contacts receive campaigns. Consent is the whole game on WhatsApp — and the law in AU/UK."
        action={
          <div className="flex gap-2">
            <Button onClick={() => setPanel(panel === "import" ? "none" : "import")}>{panel === "import" ? "Close" : "Import CSV"}</Button>
            <Button variant="primary" onClick={() => setPanel(panel === "add" ? "none" : "add")}>{panel === "add" ? "Close" : "Add contact"}</Button>
          </div>
        }
      />

      {panel === "add" && (
        <Card className="mb-6">
          <form onSubmit={submitAdd} className="space-y-5" noValidate>
            <div className="grid gap-5 sm:grid-cols-3">
              <Field label="Name">
                <TextInput value={name} onChange={(e) => setName(e.target.value)} required autoFocus />
              </Field>
              <Field label="WhatsApp number" hint="Full international format, digits only — e.g. 614XXXXXXXX or 447XXXXXXXXX.">
                <TextInput value={waId} onChange={(e) => setWaId(e.target.value)} placeholder="61412345678" inputMode="tel" required />
              </Field>
              <Field label="Tags" hint="Comma-separated, e.g. customer, sydney">
                <TextInput value={tags} onChange={(e) => setTags(e.target.value)} placeholder="customer, sydney" />
              </Field>
            </div>
            <label className="flex min-h-[44px] items-start gap-3 text-sm text-ink">
              <input type="checkbox" checked={consent} onChange={(e) => setConsent(e.target.checked)} className="mt-0.5 size-4 accent-[var(--pink)]" />
              <span>
                This person gave consent to receive WhatsApp messages from us.
                <span className="block text-xs leading-relaxed text-ink-muted">
                  Consent is recorded with source + timestamp — required evidence under the AU Spam Act and UK PECR.
                </span>
              </span>
            </label>
            {formError && <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{formError}</p>}
            <div className="flex gap-3">
              <Button type="submit" variant="primary" loading={submitting} disabled={!name || !waId}>Add contact</Button>
              <Button type="button" variant="ghost" onClick={() => setPanel("none")}>Cancel</Button>
            </div>
          </form>
        </Card>
      )}

      {panel === "import" && (
        <Card className="mb-6">
          <form onSubmit={submitImport} className="space-y-5" noValidate>
            <div className="grid gap-5 sm:grid-cols-2">
              <Field label="CSV file" hint="Columns: name, wa_id, tags (tags ;-separated). First row = headers.">
                <input
                  type="file"
                  accept=".csv,text/csv"
                  onChange={(e) => onCsvFile(e.target.files?.[0])}
                  className="block w-full rounded border border-line-strong bg-card px-3 py-2 text-sm text-ink file:mr-3 file:rounded-sm file:border-0 file:bg-subtle file:px-3 file:py-1.5 file:text-sm file:text-ink"
                  aria-label="CSV file"
                />
              </Field>
              <Field label="Consent source" hint="Where did these contacts consent? This is stored on every imported row.">
                <TextInput value={importSource} onChange={(e) => setImportSource(e.target.value)} placeholder="e.g. store signup sheet, Jul 2026" />
              </Field>
            </div>
            <Field label="Or paste CSV">
              <TextArea value={csv} onChange={(e) => setCsv(e.target.value)} placeholder={"name,wa_id,tags\nLiam O'Connor,61411222333,sydney;lead"} />
            </Field>
            <label className="flex min-h-[44px] items-start gap-3 text-sm text-ink">
              <input type="checkbox" checked={importConsent} onChange={(e) => setImportConsent(e.target.checked)} className="mt-0.5 size-4 accent-[var(--pink)]" />
              <span>
                I confirm every contact in this file consented to WhatsApp messages from us.
                <span className="block text-xs leading-relaxed text-ink-muted">Importing without consent risks spam reports, a lower quality rating, and ACMA/ICO penalties.</span>
              </span>
            </label>
            {importError && <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{importError}</p>}
            {importResult && (
              <div className="rounded-2xl bg-subtle px-4 py-3 text-sm" role="status">
                <p className="font-medium text-ink">{importResult.created} imported · {importResult.skipped.length} skipped</p>
                {importResult.skipped.length > 0 && (
                  <ul className="mt-1 space-y-0.5 font-mono text-[11px] text-ink-secondary">
                    {importResult.skipped.map((s) => <li key={s.row}>row {s.row} ({s.wa_id}): {s.reason}</li>)}
                  </ul>
                )}
              </div>
            )}
            <div className="flex gap-3">
              <Button type="submit" variant="primary" loading={importing} disabled={!csv.trim() || !importConsent}>Import contacts</Button>
              <Button type="button" variant="ghost" onClick={() => setPanel("none")}>Close</Button>
            </div>
          </form>
        </Card>
      )}

      {optInTarget && (
        <Card className="mb-6 border-accent">
          <p className="text-sm font-medium text-ink">Record opt-in for {optInTarget.name}</p>
          <p className="mt-1 text-xs text-ink-muted">How did they consent? This becomes your legal evidence.</p>
          <div className="mt-3 flex flex-wrap gap-2">
            <TextInput
              value={optInSource}
              onChange={(e) => setOptInSource(e.target.value)}
              placeholder="e.g. phone call 2026-07-16, website form, SMS reply YES"
              className="flex-1"
              autoFocus
              aria-label="Consent source"
            />
            <Button variant="primary" onClick={confirmOptIn} loading={optInBusy} disabled={!optInSource.trim()}>Record opt-in</Button>
            <Button variant="ghost" onClick={() => setOptInTarget(null)}>Cancel</Button>
          </div>
        </Card>
      )}

      {contacts.length === 0 ? (
        <EmptyState
          title="No contacts yet"
          description="Add contacts with documented consent, or import your list as CSV."
          action={<Button variant="primary" onClick={() => setPanel("add")}>Add contact</Button>}
        />
      ) : (
        <Card className="overflow-x-auto p-0">
          <table className="w-full min-w-[760px] text-sm">
            <thead>
              <tr className="readout border-b border-line text-left text-ink-muted">
                <th className="px-6 py-3 font-medium">Contact</th>
                <th className="px-6 py-3 font-medium">Tags</th>
                <th className="px-6 py-3 font-medium">Consent</th>
                <th className="px-6 py-3 font-medium">24h window</th>
                <th className="px-6 py-3 text-right font-medium">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-line">
              {contacts.map((c) => (
                <tr key={c.id} className="transition-colors duration-150 hover:bg-subtle">
                  <td className="px-6 py-3">
                    <p className="font-medium text-ink">{c.name}</p>
                    <p className="tabular font-mono text-[11px] text-ink-muted">+{c.wa_id}</p>
                  </td>
                  <td className="px-6 py-3">
                    <div className="flex flex-wrap gap-1">
                      {c.tags.length === 0 ? <span className="text-xs text-ink-muted">—</span> : c.tags.map((t) => <Badge key={t}>{t}</Badge>)}
                    </div>
                  </td>
                  <td className="px-6 py-3">
                    <Badge variant={optInBadge[c.opt_in_status].variant}>{optInBadge[c.opt_in_status].label}</Badge>
                    {c.opt_in_source && <p className="mt-1 max-w-[180px] truncate text-[11px] text-ink-muted" title={c.opt_in_source}>{c.opt_in_source}</p>}
                  </td>
                  <td className="px-6 py-3">
                    {c.window_open ? <Badge variant="success">Open</Badge> : <span className="text-xs text-ink-muted">Closed</span>}
                  </td>
                  <td className="px-6 py-3 text-right">
                    <div className="flex items-center justify-end gap-1">
                      {c.opt_in_status === "opted_in" ? (
                        <>
                          <Link href={`/inbox?contact=${c.id}`} className="readout flex min-h-[32px] items-center rounded-full px-2.5 text-accent-strong transition-colors duration-150 hover:bg-accent-soft">
                            Message
                          </Link>
                          <button onClick={() => optOut(c)} className="readout min-h-[32px] rounded-full px-2.5 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger">
                            Opt out
                          </button>
                        </>
                      ) : (
                        <button
                          onClick={() => { setOptInTarget(c); setOptInSource(""); }}
                          className="readout min-h-[32px] rounded-full px-2.5 text-ink-secondary transition-colors duration-150 hover:bg-hovered hover:text-ink"
                        >
                          Record opt-in
                        </button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}
    </div>
  );
}
