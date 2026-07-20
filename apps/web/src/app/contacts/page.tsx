"use client";

import Link from "next/link";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { api } from "@/lib/api";
import {
  Badge,
  Button,
  Card,
  Checkbox,
  ConfirmDialog,
  Drawer,
  EmptyState,
  ErrorRetry,
  Field,
  Modal,
  PageHeader,
  PageSkeleton,
  SegmentedTabs,
  Select,
  Spinner,
  TextArea,
  TextInput,
  useToast,
} from "@/components/ui";
import { Contact, ContactDetail, OptInStatus, Segment } from "@/lib/types";

const optInBadge: Record<OptInStatus, { variant: "success" | "danger" | "warning"; label: string }> = {
  opted_in: { variant: "success", label: "Opted in" },
  opted_out: { variant: "danger", label: "Opted out" },
  unknown: { variant: "warning", label: "No consent" },
};

type ConsentFilter = "all" | OptInStatus;
type SortKey = "recent" | "name" | "active";

interface ImportResult {
  created: number;
  skipped: { row: number; wa_id: string; reason: string }[];
}

const digits = (s: string) => s.replace(/\D/g, "");
const fmtDate = (s: string) => new Date(s).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
const sameSet = (a: string[], b: string[]) => a.length === b.length && [...a].sort().join("|") === [...b].sort().join("|");

function windowLeft(lastInboundAt: string | null): string | null {
  if (!lastInboundAt) return null;
  const ms = new Date(lastInboundAt).getTime() + 24 * 60 * 60 * 1000 - Date.now();
  if (ms <= 0) return null;
  const h = Math.floor(ms / 3_600_000);
  return h >= 1 ? `${h}h left` : `${Math.max(1, Math.floor(ms / 60_000))}m left`;
}

function toCsv(rows: Contact[]): string {
  const head = ["name", "wa_id", "tags", "opt_in_status", "opt_in_source", "opted_in_at"];
  const esc = (v: string) => (/[",\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v);
  const lines = rows.map((c) =>
    [c.name, c.wa_id, c.tags.join(";"), c.opt_in_status, c.opt_in_source ?? "", c.opted_in_at ?? ""]
      .map((x) => esc(String(x)))
      .join(","),
  );
  return [head.join(","), ...lines].join("\n");
}

function downloadCsv(filename: string, content: string) {
  const blob = new Blob([content], { type: "text/csv;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = filename;
  a.click();
  URL.revokeObjectURL(url);
}

const consentLabel: Record<ConsentFilter, string> = {
  all: "Everyone", opted_in: "Opted in", unknown: "No consent", opted_out: "Opted out",
};

export default function ContactsPage() {
  const toast = useToast();
  const [contacts, setContacts] = useState<Contact[] | null>(null);
  const [segments, setSegments] = useState<Segment[]>([]);
  const [error, setError] = useState<string | null>(null);

  // overlays
  const [modal, setModal] = useState<"none" | "add" | "import">("none");
  const [optInTarget, setOptInTarget] = useState<Contact | null>(null);
  const [optOutTarget, setOptOutTarget] = useState<Contact | null>(null);
  const [deleteTarget, setDeleteTarget] = useState<Contact | null>(null);

  // toolbar
  const [search, setSearch] = useState("");
  const [consent, setConsent] = useState<ConsentFilter>("all");
  const [windowOnly, setWindowOnly] = useState(false);
  const [tagsInclude, setTagsInclude] = useState<string[]>([]);
  const [tagsExclude, setTagsExclude] = useState<string[]>([]);
  const [sort, setSort] = useState<SortKey>("recent");
  const [tagMenuOpen, setTagMenuOpen] = useState(false);
  const tagBtnRef = useRef<HTMLButtonElement>(null);
  const tagPanelRef = useRef<HTMLDivElement>(null);

  // segments
  const [saveSegOpen, setSaveSegOpen] = useState(false);
  const [segName, setSegName] = useState("");
  const [savingSeg, setSavingSeg] = useState(false);
  const [manageOpen, setManageOpen] = useState(false);
  const [renaming, setRenaming] = useState<Segment | null>(null);
  const [renameValue, setRenameValue] = useState("");
  const [deleteSeg, setDeleteSeg] = useState<Segment | null>(null);
  const [segBusy, setSegBusy] = useState(false);

  // selection + bulk
  const [selected, setSelected] = useState<Set<number>>(new Set());
  const [bulkOptOutOpen, setBulkOptOutOpen] = useState(false);
  const [bulkTagOpen, setBulkTagOpen] = useState(false);
  const [bulkTag, setBulkTag] = useState("");
  const [bulkBusy, setBulkBusy] = useState(false);

  // detail drawer
  const [detailId, setDetailId] = useState<number | null>(null);
  const [detail, setDetail] = useState<ContactDetail | null>(null);
  const [detailErr, setDetailErr] = useState<string | null>(null);
  const [editing, setEditing] = useState(false);
  const [editName, setEditName] = useState("");
  const [editTags, setEditTags] = useState("");
  const [editWaId, setEditWaId] = useState("");
  const [savingEdit, setSavingEdit] = useState(false);
  const [deletingDetail, setDeletingDetail] = useState(false);

  // add form
  const [name, setName] = useState("");
  const [waId, setWaId] = useState("");
  const [tags, setTags] = useState("");
  const [addConsent, setAddConsent] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [formError, setFormError] = useState<string | null>(null);
  const [nameError, setNameError] = useState<string | null>(null);
  const [waIdError, setWaIdError] = useState<string | null>(null);

  // import form
  const [csv, setCsv] = useState("");
  const [importSource, setImportSource] = useState("");
  const [importConsent, setImportConsent] = useState(false);
  const [importing, setImporting] = useState(false);
  const [importError, setImportError] = useState<string | null>(null);
  const [importResult, setImportResult] = useState<ImportResult | null>(null);

  // opt-in evidence
  const [optInSource, setOptInSource] = useState("");
  const [optInBusy, setOptInBusy] = useState(false);
  const [optOutBusy, setOptOutBusy] = useState(false);

  const load = useCallback(() => {
    setError(null);
    api<Contact[]>("/v1/contacts").then(setContacts).catch((e) => setError(e.message));
  }, []);

  const loadSegments = useCallback(() => {
    api<Segment[]>("/v1/segments").then(setSegments).catch(() => setSegments([]));
  }, []);

  useEffect(() => { load(); loadSegments(); }, [load, loadSegments]);

  useEffect(() => {
    if (detailId == null) return;
    setDetail(null);
    setDetailErr(null);
    setEditing(false);
    api<ContactDetail>(`/v1/contacts/${detailId}`).then(setDetail).catch((e) => setDetailErr(e instanceof Error ? e.message : "Could not load contact."));
  }, [detailId]);

  // Tag popover: Esc closes + focus into the panel / back to the trigger.
  useEffect(() => {
    if (!tagMenuOpen) return;
    tagPanelRef.current?.querySelector<HTMLElement>("button")?.focus();
    function onKey(e: KeyboardEvent) {
      if (e.key === "Escape") {
        e.preventDefault();
        setTagMenuOpen(false);
        tagBtnRef.current?.focus();
      }
    }
    document.addEventListener("keydown", onKey);
    return () => document.removeEventListener("keydown", onKey);
  }, [tagMenuOpen]);

  // ---- derived ------------------------------------------------------------

  const counts = useMemo(() => {
    const c = contacts ?? [];
    return {
      total: c.length,
      opted_in: c.filter((x) => x.opt_in_status === "opted_in").length,
      unknown: c.filter((x) => x.opt_in_status === "unknown").length,
      opted_out: c.filter((x) => x.opt_in_status === "opted_out").length,
      windows: c.filter((x) => x.window_open).length,
    };
  }, [contacts]);

  const allTags = useMemo(() => {
    const set = new Set<string>();
    (contacts ?? []).forEach((c) => c.tags.forEach((t) => set.add(t)));
    return [...set].sort((a, b) => a.localeCompare(b));
  }, [contacts]);

  const filtered = useMemo(() => {
    let list = contacts ?? [];
    if (consent !== "all") list = list.filter((c) => c.opt_in_status === consent);
    if (windowOnly) list = list.filter((c) => c.window_open);
    if (tagsInclude.length) list = list.filter((c) => tagsInclude.some((t) => c.tags.includes(t)));
    if (tagsExclude.length) list = list.filter((c) => !tagsExclude.some((t) => c.tags.includes(t)));
    const q = search.trim().toLowerCase();
    if (q) {
      const qd = digits(q);
      list = list.filter((c) => c.name.toLowerCase().includes(q) || (qd.length > 0 && c.wa_id.includes(qd)));
    }
    const sorted = [...list];
    if (sort === "name") sorted.sort((a, b) => a.name.localeCompare(b.name));
    else if (sort === "active") sorted.sort((a, b) => (b.last_inbound_at ?? "").localeCompare(a.last_inbound_at ?? ""));
    else sorted.sort((a, b) => b.created_at.localeCompare(a.created_at));
    return sorted;
  }, [contacts, consent, windowOnly, tagsInclude, tagsExclude, search, sort]);

  const criteriaActive = consent !== "all" || windowOnly || tagsInclude.length > 0 || tagsExclude.length > 0;
  const filtersActive = criteriaActive || search.trim() !== "";

  // which saved segment (if any) matches the current criteria
  const activeSegment = useMemo(
    () => segments.find((s) => s.status === consent && s.window_only === windowOnly && sameSet(s.tags_include, tagsInclude) && sameSet(s.tags_exclude, tagsExclude)) ?? null,
    [segments, consent, windowOnly, tagsInclude, tagsExclude],
  );

  function clearFilters() {
    setConsent("all");
    setWindowOnly(false);
    setTagsInclude([]);
    setTagsExclude([]);
    setSearch("");
  }

  function applySegment(s: Segment) {
    setConsent(s.status);
    setWindowOnly(s.window_only);
    setTagsInclude(s.tags_include);
    setTagsExclude(s.tags_exclude);
    setSearch("");
  }

  function cycleTag(tag: string) {
    if (tagsInclude.includes(tag)) {
      setTagsInclude((v) => v.filter((t) => t !== tag));
      setTagsExclude((v) => [...v, tag]);
    } else if (tagsExclude.includes(tag)) {
      setTagsExclude((v) => v.filter((t) => t !== tag));
    } else {
      setTagsInclude((v) => [...v, tag]);
    }
  }

  const campaignHref = (s: { tags_include: string[]; tags_exclude: string[] }) =>
    `/campaigns/new?tags=${encodeURIComponent(s.tags_include.join(","))}&exclude=${encodeURIComponent(s.tags_exclude.join(","))}`;

  // ---- selection ----------------------------------------------------------

  const selectedRows = useMemo(() => (contacts ?? []).filter((c) => selected.has(c.id)), [contacts, selected]);
  const filteredIds = useMemo(() => filtered.map((c) => c.id), [filtered]);
  const allFilteredSelected = filteredIds.length > 0 && filteredIds.every((id) => selected.has(id));
  const someFilteredSelected = filteredIds.some((id) => selected.has(id));

  function toggleOne(id: number) {
    setSelected((prev) => {
      const next = new Set(prev);
      next.has(id) ? next.delete(id) : next.add(id);
      return next;
    });
  }
  function toggleAllFiltered() {
    setSelected((prev) => {
      const next = new Set(prev);
      if (allFilteredSelected) filteredIds.forEach((id) => next.delete(id));
      else filteredIds.forEach((id) => next.add(id));
      return next;
    });
  }
  const clearSelection = () => setSelected(new Set());

  // ---- segment mutations --------------------------------------------------

  async function saveSegment(e: React.FormEvent) {
    e.preventDefault();
    if (!segName.trim()) return;
    setSavingSeg(true);
    try {
      await api<Segment>("/v1/segments", {
        method: "POST",
        body: JSON.stringify({ name: segName.trim(), status: consent, window_only: windowOnly, tags_include: tagsInclude, tags_exclude: tagsExclude }),
      });
      toast.show("success", `Segment “${segName.trim()}” saved`);
      setSaveSegOpen(false);
      setSegName("");
      loadSegments();
    } catch (err) {
      toast.show("error", err instanceof Error ? err.message : "Could not save segment.");
    } finally {
      setSavingSeg(false);
    }
  }

  async function renameSegment(e: React.FormEvent) {
    e.preventDefault();
    if (!renaming || !renameValue.trim()) return;
    setSegBusy(true);
    try {
      await api(`/v1/segments/${renaming.id}`, { method: "PATCH", body: JSON.stringify({ name: renameValue.trim() }) });
      toast.show("success", "Segment renamed");
      setRenaming(null);
      loadSegments();
    } catch (err) {
      toast.show("error", err instanceof Error ? err.message : "Could not rename.");
    } finally {
      setSegBusy(false);
    }
  }

  async function confirmDeleteSegment() {
    if (!deleteSeg) return;
    setSegBusy(true);
    try {
      await api(`/v1/segments/${deleteSeg.id}`, { method: "DELETE" });
      toast.show("success", `Segment “${deleteSeg.name}” deleted`);
      setDeleteSeg(null);
      loadSegments();
    } catch (err) {
      toast.show("error", err instanceof Error ? err.message : "Could not delete.");
    } finally {
      setSegBusy(false);
    }
  }

  // ---- contact mutations --------------------------------------------------

  // Field-level validation for the Add form — error shown by the field, first error focused.
  function validateName(v: string) {
    const err = v.trim() ? null : "Name is required.";
    setNameError(err);
    return err;
  }
  function validateWaId(v: string) {
    const d = digits(v);
    const err = !d ? "WhatsApp number is required." : /^\d{8,15}$/.test(d) ? null : "Enter 8–15 digits — full international format, no “+”.";
    setWaIdError(err);
    return err;
  }

  async function submitAdd(e: React.FormEvent) {
    e.preventDefault();
    setFormError(null);
    const nErr = validateName(name);
    const wErr = validateWaId(waId);
    if (nErr) { document.getElementById("add-name")?.focus(); return; }
    if (wErr) { document.getElementById("add-waid")?.focus(); return; }
    setSubmitting(true);
    try {
      await api<Contact>("/v1/contacts", {
        method: "POST",
        body: JSON.stringify({
          name, wa_id: digits(waId), consent: addConsent,
          opt_in_source: addConsent ? "manual_entry" : undefined,
          tags: tags.split(",").map((t) => t.trim()).filter(Boolean),
        }),
      });
      toast.show("success", `${name} added${addConsent ? " · consent recorded" : ""}`);
      setName(""); setWaId(""); setTags(""); setAddConsent(false); setModal("none");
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
      toast.show("success", `${result.created} imported · ${result.skipped.length} skipped`);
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
      toast.show("success", `${optInTarget.name} opted in`);
      const id = optInTarget.id;
      setOptInTarget(null);
      setOptInSource("");
      load();
      if (detailId === id) refreshDetail(id);
    } catch (err) {
      toast.show("error", err instanceof Error ? err.message : "Could not record opt-in.");
    } finally {
      setOptInBusy(false);
    }
  }

  async function confirmOptOut() {
    if (!optOutTarget) return;
    setOptOutBusy(true);
    try {
      await api(`/v1/contacts/${optOutTarget.id}/opt_out`, { method: "PATCH" });
      toast.show("success", `${optOutTarget.name} opted out — removed from campaigns`);
      const id = optOutTarget.id;
      setOptOutTarget(null);
      load();
      if (detailId === id) refreshDetail(id);
    } catch (err) {
      toast.show("error", err instanceof Error ? err.message : "Could not opt out.");
    } finally {
      setOptOutBusy(false);
    }
  }

  async function runBulk(op: "opt_out" | "add_tag" | "remove_tag", tag?: string) {
    setBulkBusy(true);
    try {
      const res = await api<{ affected: number }>("/v1/contacts/bulk", {
        method: "POST",
        body: JSON.stringify({ ids: [...selected], op, tag }),
      });
      const verb = op === "opt_out" ? "opted out" : op === "add_tag" ? `tagged “${tag}”` : `untagged “${tag}”`;
      toast.show("success", `${res.affected} contact${res.affected === 1 ? "" : "s"} ${verb}`);
      setBulkOptOutOpen(false);
      setBulkTagOpen(false);
      setBulkTag("");
      clearSelection();
      load();
    } catch (err) {
      toast.show("error", err instanceof Error ? err.message : "Bulk action failed.");
    } finally {
      setBulkBusy(false);
    }
  }

  function exportCsv(rows: Contact[], scope: string) {
    if (rows.length === 0) return;
    const stamp = new Date().toISOString().slice(0, 10);
    downloadCsv(`sandesh-contacts-${scope}-${stamp}.csv`, toCsv(rows));
    toast.show("success", `Exported ${rows.length} contact${rows.length === 1 ? "" : "s"}`);
  }

  function refreshDetail(id: number) {
    api<ContactDetail>(`/v1/contacts/${id}`).then(setDetail).catch(() => {});
  }

  function openEdit() {
    if (!detail) return;
    setEditName(detail.name);
    setEditTags(detail.tags.join(", "));
    setEditWaId(detail.wa_id);
    setEditing(true);
  }

  async function saveEdit() {
    if (!detail) return;
    setSavingEdit(true);
    try {
      const updated = await api<Contact>(`/v1/contacts/${detail.id}`, {
        method: "PATCH",
        body: JSON.stringify({ name: editName, wa_id: digits(editWaId), tags: editTags.split(",").map((t) => t.trim()).filter(Boolean) }),
      });
      toast.show("success", "Contact updated");
      setEditing(false);
      setDetail((d) => (d ? { ...d, ...updated } : d));
      load();
    } catch (err) {
      toast.show("error", err instanceof Error ? err.message : "Could not save.");
    } finally {
      setSavingEdit(false);
    }
  }

  async function confirmDelete() {
    const target = deleteTarget;
    if (!target) return;
    setDeletingDetail(true);
    try {
      await api(`/v1/contacts/${target.id}`, { method: "DELETE" });
      toast.show("success", `${target.name} deleted`);
      setDeleteTarget(null);
      if (detailId === target.id) setDetailId(null);
      setSelected((prev) => { const next = new Set(prev); next.delete(target.id); return next; });
      load();
    } catch (err) {
      toast.show("error", err instanceof Error ? err.message : "Could not delete.");
    } finally {
      setDeletingDetail(false);
    }
  }

  if (error) return <ErrorRetry message={error} onRetry={load} />;
  if (!contacts) return <PageSkeleton />;

  const hasContacts = contacts.length > 0;
  const tagFilterCount = tagsInclude.length + tagsExclude.length;

  // ---- shared row pieces --------------------------------------------------

  function RowActions({ c }: { c: Contact }) {
    if (c.opt_in_status === "opted_in") {
      return (
        <>
          <Link href={`/inbox?contact=${c.id}`} onClick={(e) => e.stopPropagation()} className="readout inline-flex min-h-[32px] items-center rounded-full px-2.5 text-accent-strong transition-colors duration-150 hover:bg-accent-soft">Message</Link>
          <button onClick={(e) => { e.stopPropagation(); setOptOutTarget(c); }} className="readout min-h-[32px] rounded-full px-2.5 text-ink-muted transition-colors duration-150 hover:bg-hovered hover:text-danger">Opt out</button>
        </>
      );
    }
    return (
      <button onClick={(e) => { e.stopPropagation(); setOptInTarget(c); setOptInSource(""); }} className="readout min-h-[32px] rounded-full px-2.5 text-ink-secondary transition-colors duration-150 hover:bg-hovered hover:text-ink">Record opt-in</button>
    );
  }

  function TagChips({ c }: { c: Contact }) {
    if (c.tags.length === 0) return <span className="text-xs text-ink-muted">—</span>;
    return (
      <div className="flex flex-wrap gap-1">
        {c.tags.map((t) => {
          const inc = tagsInclude.includes(t);
          const exc = tagsExclude.includes(t);
          return (
            <button key={t} onClick={(e) => { e.stopPropagation(); if (!inc && !exc) setTagsInclude((v) => [...v, t]); }} title={`Filter by “${t}”`}
              className={`springy readout rounded-full px-2.5 py-1 ${inc ? "bg-accent text-white" : exc ? "bg-danger-soft text-danger line-through" : "bg-subtle text-ink-secondary hover:bg-hovered"}`}>
              {t}
            </button>
          );
        })}
      </div>
    );
  }

  function WindowCell({ c }: { c: Contact }) {
    const left = windowLeft(c.last_inbound_at);
    if (c.window_open) {
      return (
        <span className="inline-flex items-center gap-1.5">
          <Badge variant="success">Yes</Badge>
          {left && <span className="tabular text-[11px] text-ink-muted">{left}</span>}
        </span>
      );
    }
    return <span className="text-xs text-ink-muted">Template only</span>;
  }

  return (
    <div className="animate-fade-in">
      <PageHeader
        title="Contacts"
        subtitle="Only opted-in contacts receive campaigns. Consent is the whole game on WhatsApp — and the law in AU/UK."
        action={
          <div className="flex gap-2">
            {hasContacts && <Button onClick={() => exportCsv(filtered, filtersActive ? "filtered" : "all")}>Export CSV</Button>}
            <Button onClick={() => { setImportError(null); setImportResult(null); setModal("import"); }}>Import CSV</Button>
            <Button variant="primary" onClick={() => { setFormError(null); setNameError(null); setWaIdError(null); setModal("add"); }}>Add contact</Button>
          </div>
        }
      />

      {!hasContacts ? (
        <EmptyState title="No contacts yet" description="Add contacts with documented consent, or import your list as CSV."
          action={<Button variant="primary" onClick={() => setModal("add")}>Add contact</Button>} />
      ) : (
        <>
          {/* Overview */}
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            <StatFilter label="All contacts" value={counts.total} active={consent === "all" && !windowOnly && tagFilterCount === 0}
              onClick={() => { clearFilters(); }} />
            <StatFilter label="Opted in" value={counts.opted_in} tone="success" active={consent === "opted_in"}
              onClick={() => { setConsent("opted_in"); setWindowOnly(false); }} />
            <StatFilter label="Can message now" value={counts.windows} tone="accent" active={windowOnly} hint="24h window open"
              onClick={() => setWindowOnly((v) => !v)} />
            <StatFilter label="No consent" value={counts.unknown} tone="warning" active={consent === "unknown"}
              onClick={() => { setConsent("unknown"); setWindowOnly(false); }} />
          </div>

          {/* Segments bar */}
          {(segments.length > 0 || criteriaActive) && (
            <div className="mt-5 flex flex-wrap items-center gap-2">
              <span className="readout mr-1 text-ink-muted">Segments</span>
              {segments.map((s) => (
                <button key={s.id} onClick={() => applySegment(s)}
                  className={`springy readout rounded-full border px-3 py-1.5 ${activeSegment?.id === s.id ? "border-accent bg-accent text-white" : "border-line bg-card text-ink-secondary hover:border-line-strong"}`}>
                  {s.name}
                </button>
              ))}
              {criteriaActive && !activeSegment && (
                <button onClick={() => { setSegName(""); setSaveSegOpen(true); }} className="readout rounded-full border border-dashed border-accent px-3 py-1.5 text-accent-strong hover:bg-accent-soft">
                  + Save current
                </button>
              )}
              {activeSegment && (
                <Link href={campaignHref(activeSegment)} className="readout rounded-full bg-accent-soft px-3 py-1.5 text-accent-strong hover:bg-accent-soft/70">
                  Use in campaign →
                </Link>
              )}
              {segments.length > 0 && (
                <button onClick={() => setManageOpen(true)} className="readout rounded-full px-2.5 py-1.5 text-ink-muted hover:bg-hovered hover:text-ink">Manage</button>
              )}
            </div>
          )}

          {/* Toolbar */}
          <div className="mt-4 flex flex-col gap-3 lg:flex-row lg:items-center lg:justify-between">
            <div className="relative w-full lg:max-w-xs">
              <span aria-hidden className="pointer-events-none absolute left-3.5 top-1/2 -translate-y-1/2 text-ink-muted">
                <svg viewBox="0 0 20 20" className="size-4" fill="none" stroke="currentColor" strokeWidth="2"><circle cx="9" cy="9" r="6" /><path d="M14 14l4 4" strokeLinecap="round" /></svg>
              </span>
              <input type="search" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Search name or number" aria-label="Search contacts"
                className="min-h-[44px] w-full rounded-full border-2 border-line bg-card pl-10 pr-4 text-sm text-ink placeholder:text-ink-muted transition-colors duration-150 hover:border-line-strong focus:border-accent focus:outline-none" />
            </div>
            <div className="flex flex-wrap items-center gap-2">
              <SegmentedTabs<ConsentFilter> ariaLabel="Filter by consent" value={consent} onChange={(v) => setConsent(v)}
                options={[
                  { value: "all", label: "All", count: counts.total },
                  { value: "opted_in", label: "Opted in", count: counts.opted_in },
                  { value: "unknown", label: "No consent", count: counts.unknown },
                  { value: "opted_out", label: "Opted out", count: counts.opted_out },
                ]} />
              {allTags.length > 0 && (
                <div className="relative">
                  <button onClick={() => setTagMenuOpen((v) => !v)} aria-expanded={tagMenuOpen}
                    className={`springy inline-flex min-h-[44px] items-center gap-2 rounded-full border-2 px-4 text-sm font-semibold ${tagFilterCount > 0 ? "border-accent text-accent-strong" : "border-line text-ink-secondary hover:border-line-strong"}`}>
                    Tags
                    {tagFilterCount > 0 && <span className="tabular readout rounded-full bg-accent-soft px-1.5 py-0.5 text-accent-strong">{tagFilterCount}</span>}
                    <svg viewBox="0 0 20 20" className="size-3.5" fill="none" stroke="currentColor" strokeWidth="2"><path d="M5 8l5 5 5-5" strokeLinecap="round" strokeLinejoin="round" /></svg>
                  </button>
                  {tagMenuOpen && (
                    <>
                      <div className="fixed inset-0 z-30" onClick={() => setTagMenuOpen(false)} aria-hidden />
                      <div className="shadow-candy-lg absolute right-0 z-40 mt-2 max-h-80 w-64 overflow-y-auto rounded-2xl border border-line bg-card p-3">
                        <p className="readout mb-2 px-1 text-ink-muted">Click cycles: include → exclude → off</p>
                        <div className="flex flex-wrap gap-1.5">
                          {allTags.map((t) => {
                            const inc = tagsInclude.includes(t);
                            const exc = tagsExclude.includes(t);
                            return (
                              <button key={t} onClick={() => cycleTag(t)}
                                className={`springy readout rounded-full border px-2.5 py-1 ${inc ? "border-accent bg-accent text-white" : exc ? "border-danger bg-danger-soft text-danger line-through" : "border-line text-ink-secondary hover:border-line-strong"}`}>
                                {inc ? "✓ " : exc ? "− " : ""}{t}
                              </button>
                            );
                          })}
                        </div>
                        {tagFilterCount > 0 && (
                          <button onClick={() => { setTagsInclude([]); setTagsExclude([]); }} className="readout mt-3 w-full rounded-full bg-subtle py-1.5 text-ink-secondary hover:bg-hovered">Clear tags</button>
                        )}
                      </div>
                    </>
                  )}
                </div>
              )}
              <Select value={sort} onChange={(e) => setSort(e.target.value as SortKey)} aria-label="Sort contacts" className="!min-h-[44px] !w-auto !rounded-full !py-0 !pl-4 !pr-8">
                <option value="recent">Newest first</option>
                <option value="name">Name A–Z</option>
                <option value="active">Recently active</option>
              </Select>
            </div>
          </div>

          {filtersActive && (
            <div className="mt-3 flex flex-wrap items-center gap-2 text-xs text-ink-secondary">
              <span className="tabular">Showing {filtered.length} of {counts.total}</span>
              {tagsInclude.map((t) => <span key={`i${t}`} className="readout rounded-full bg-accent-soft px-2 py-0.5 text-accent-strong">+{t}</span>)}
              {tagsExclude.map((t) => <span key={`e${t}`} className="readout rounded-full bg-danger-soft px-2 py-0.5 text-danger">−{t}</span>)}
              <button onClick={clearFilters} className="readout rounded-full px-2 py-0.5 text-accent-strong hover:bg-accent-soft">Clear filters</button>
            </div>
          )}

          {/* Screen-reader status: announces filter/search results as they change. */}
          <p className="sr-only" role="status" aria-live="polite">
            Showing {filtered.length} of {counts.total} contacts
          </p>

          {filtered.length === 0 ? (
            <div className="mt-4">
              <EmptyState title="No contacts match" description="Try a different search or clear the filters to see your whole list."
                action={<Button variant="secondary" onClick={clearFilters}>Clear filters</Button>} />
            </div>
          ) : (
            <>
              {/* Desktop table */}
              <Card className="mt-4 hidden overflow-x-auto p-0 sm:block">
                <table className="w-full min-w-[760px] text-sm">
                  <thead>
                    <tr className="readout border-b border-line text-left text-ink-muted">
                      <th scope="col" className="w-10 py-3 pl-6">
                        <input type="checkbox" checked={allFilteredSelected}
                          ref={(el) => { if (el) el.indeterminate = !allFilteredSelected && someFilteredSelected; }}
                          onChange={toggleAllFiltered} aria-label="Select all shown"
                          className="size-[18px] shrink-0 cursor-pointer rounded-md accent-[var(--pink)]" />
                      </th>
                      <th scope="col" className="px-4 py-3 font-medium">Contact</th>
                      <th scope="col" className="px-4 py-3 font-medium">Tags</th>
                      <th scope="col" className="px-4 py-3 font-medium">Consent</th>
                      <th scope="col" className="px-4 py-3 font-medium"><span title="Free-form messages are allowed only within 24h of the contact's last reply. Otherwise, use an approved template.">Can message now</span></th>
                      <th scope="col" className="px-6 py-3 text-right font-medium">Actions</th>
                    </tr>
                  </thead>
                  <tbody className="divide-y divide-line">
                    {filtered.map((c) => (
                      <tr key={c.id} onClick={() => setDetailId(c.id)}
                        className={`cursor-pointer transition-colors duration-150 hover:bg-subtle ${selected.has(c.id) ? "bg-accent-soft/40" : ""}`}>
                        <td className="py-3 pl-6" onClick={(e) => e.stopPropagation()}>
                          <Checkbox checked={selected.has(c.id)} onChange={() => toggleOne(c.id)} aria-label={`Select ${c.name}`} />
                        </td>
                        <td className="px-4 py-3">
                          <button onClick={(e) => { e.stopPropagation(); setDetailId(c.id); }} className="rounded-lg text-left">
                            <p className="font-medium text-ink hover:text-accent-strong">{c.name}</p>
                            <p className="tabular font-mono text-[11px] text-ink-muted">+{c.wa_id}</p>
                          </button>
                        </td>
                        <td className="px-4 py-3"><TagChips c={c} /></td>
                        <td className="px-4 py-3">
                          <Badge variant={optInBadge[c.opt_in_status].variant}>{optInBadge[c.opt_in_status].label}</Badge>
                          {c.opt_in_source && <p className="mt-1 max-w-[200px] truncate text-[11px] text-ink-muted" title={c.opt_in_source}>{c.opt_in_source}</p>}
                        </td>
                        <td className="px-4 py-3"><WindowCell c={c} /></td>
                        <td className="px-6 py-3"><div className="flex items-center justify-end gap-1"><RowActions c={c} /></div></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </Card>

              {/* Mobile cards */}
              <ul className="mt-4 space-y-3 sm:hidden">
                {filtered.map((c) => (
                  <li key={c.id}>
                    <Card className={`!p-4 ${selected.has(c.id) ? "border-accent" : ""}`}>
                      <div className="flex items-start gap-3">
                        <Checkbox checked={selected.has(c.id)} onChange={() => toggleOne(c.id)} aria-label={`Select ${c.name}`} className="mt-1" />
                        <button onClick={() => setDetailId(c.id)} className="min-w-0 flex-1 text-left">
                          <p className="truncate font-semibold text-ink">{c.name}</p>
                          <p className="tabular font-mono text-[11px] text-ink-muted">+{c.wa_id}</p>
                        </button>
                        <Badge variant={optInBadge[c.opt_in_status].variant}>{optInBadge[c.opt_in_status].label}</Badge>
                      </div>
                      <div className="mt-3"><TagChips c={c} /></div>
                      <div className="mt-3 flex items-center justify-between gap-2">
                        <WindowCell c={c} />
                        <div className="flex items-center gap-1"><RowActions c={c} /></div>
                      </div>
                    </Card>
                  </li>
                ))}
              </ul>
            </>
          )}
        </>
      )}

      {/* Bulk action bar */}
      {selected.size > 0 && (
        <div className="animate-pop-in fixed inset-x-0 bottom-4 z-40 flex justify-center px-4">
          <div className="shadow-candy-lg flex flex-wrap items-center gap-2 rounded-full border border-line bg-card px-4 py-2.5">
            <span className="tabular readout px-1 text-ink-secondary">{selected.size} selected</span>
            <span aria-hidden className="h-5 w-px bg-line" />
            <button onClick={() => setBulkTagOpen(true)} className="readout min-h-[36px] rounded-full px-3 text-ink-secondary hover:bg-hovered hover:text-ink">Add tag</button>
            <button onClick={() => setBulkOptOutOpen(true)} className="readout min-h-[36px] rounded-full px-3 text-ink-secondary hover:bg-hovered hover:text-danger">Opt out</button>
            <button onClick={() => exportCsv(selectedRows, "selected")} className="readout min-h-[36px] rounded-full px-3 text-ink-secondary hover:bg-hovered hover:text-ink">Export</button>
            <button onClick={clearSelection} className="readout min-h-[36px] rounded-full px-3 text-ink-muted hover:bg-hovered hover:text-ink">Clear</button>
          </div>
        </div>
      )}

      {/* Save segment modal */}
      <Modal open={saveSegOpen} onClose={() => setSaveSegOpen(false)} title="Save as segment" description="Reuse this filter later and turn it into a campaign audience." size="sm">
        <form onSubmit={saveSegment} className="space-y-4">
          <Field label="Segment name"><TextInput value={segName} onChange={(e) => setSegName(e.target.value)} placeholder="e.g. Sydney customers" autoFocus /></Field>
          <div className="rounded-2xl bg-subtle px-4 py-3 text-xs text-ink-secondary">
            <p className="readout mb-1 text-ink-muted">This segment</p>
            <p>Consent: <b className="text-ink">{consentLabel[consent]}</b>{windowOnly ? " · can message now" : ""}</p>
            {tagsInclude.length > 0 && <p>Include: {tagsInclude.join(", ")}</p>}
            {tagsExclude.length > 0 && <p>Exclude: {tagsExclude.join(", ")}</p>}
          </div>
          <div className="flex justify-end gap-2">
            <Button type="button" variant="ghost" onClick={() => setSaveSegOpen(false)}>Cancel</Button>
            <Button type="submit" variant="primary" loading={savingSeg} disabled={!segName.trim()}>Save segment</Button>
          </div>
        </form>
      </Modal>

      {/* Manage segments modal */}
      <Modal open={manageOpen} onClose={() => setManageOpen(false)} title="Manage segments" description="Rename, delete, or launch a campaign from a saved segment." size="md">
        {segments.length === 0 ? (
          <p className="text-sm text-ink-muted">No saved segments yet.</p>
        ) : (
          <ul className="space-y-2">
            {segments.map((s) => (
              <li key={s.id} className="flex flex-wrap items-center justify-between gap-2 rounded-2xl border border-line px-4 py-3">
                <div className="min-w-0">
                  <p className="font-semibold text-ink">{s.name}</p>
                  <p className="text-xs text-ink-muted">
                    {consentLabel[s.status]}{s.window_only ? " · can message now" : ""}
                    {s.tags_include.length > 0 ? ` · +${s.tags_include.join(", ")}` : ""}
                    {s.tags_exclude.length > 0 ? ` · −${s.tags_exclude.join(", ")}` : ""}
                  </p>
                </div>
                <div className="flex items-center gap-1">
                  <Link href={campaignHref(s)} className="readout rounded-full px-2.5 py-1 text-accent-strong hover:bg-accent-soft">Campaign →</Link>
                  <button onClick={() => { setRenaming(s); setRenameValue(s.name); }} className="readout rounded-full px-2.5 py-1 text-ink-secondary hover:bg-hovered hover:text-ink">Rename</button>
                  <button onClick={() => setDeleteSeg(s)} className="readout rounded-full px-2.5 py-1 text-ink-muted hover:bg-hovered hover:text-danger">Delete</button>
                </div>
              </li>
            ))}
          </ul>
        )}
      </Modal>

      {/* Rename segment modal */}
      <Modal open={!!renaming} onClose={() => setRenaming(null)} title="Rename segment" size="sm">
        <form onSubmit={renameSegment} className="space-y-4">
          <Field label="Name"><TextInput value={renameValue} onChange={(e) => setRenameValue(e.target.value)} autoFocus /></Field>
          <div className="flex justify-end gap-2">
            <Button type="button" variant="ghost" onClick={() => setRenaming(null)}>Cancel</Button>
            <Button type="submit" variant="primary" loading={segBusy} disabled={!renameValue.trim()}>Save</Button>
          </div>
        </form>
      </Modal>

      <ConfirmDialog open={!!deleteSeg} onClose={() => setDeleteSeg(null)} onConfirm={confirmDeleteSegment} loading={segBusy}
        title="Delete segment?" confirmLabel="Delete"
        message={deleteSeg ? (<>Removes the saved segment <b className="text-ink">{deleteSeg.name}</b>. Your contacts are not affected.</>) : null} />

      {/* Add contact modal */}
      <Modal open={modal === "add"} onClose={() => setModal("none")} title="Add contact" description="One person, with their consent on record." size="lg">
        <form onSubmit={submitAdd} className="space-y-5" noValidate>
          <div className="grid gap-5 sm:grid-cols-3">
            <Field label="Name">
              <TextInput id="add-name" value={name} onChange={(e) => { setName(e.target.value); if (nameError) validateName(e.target.value); }} onBlur={(e) => validateName(e.target.value)} aria-invalid={!!nameError} autoFocus />
              {nameError && <p role="alert" className="mt-1 text-xs text-danger">{nameError}</p>}
            </Field>
            <Field label="WhatsApp number" hint="Full international format, digits only — e.g. 614XXXXXXXX or 447XXXXXXXXX.">
              <TextInput id="add-waid" value={waId} onChange={(e) => { setWaId(e.target.value); if (waIdError) validateWaId(e.target.value); }} onBlur={(e) => validateWaId(e.target.value)} placeholder="61412345678" inputMode="tel" aria-invalid={!!waIdError} />
              {waIdError && <p role="alert" className="mt-1 text-xs text-danger">{waIdError}</p>}
            </Field>
            <Field label="Tags" hint="Comma-separated, e.g. customer, sydney"><TextInput value={tags} onChange={(e) => setTags(e.target.value)} placeholder="customer, sydney" /></Field>
          </div>
          <label className="flex min-h-[44px] items-start gap-3 text-sm text-ink">
            <Checkbox checked={addConsent} onChange={(e) => setAddConsent(e.target.checked)} className="mt-0.5" />
            <span>This person gave consent to receive WhatsApp messages from us.
              <span className="block text-xs leading-relaxed text-ink-muted">Consent is recorded with source + timestamp — required evidence under the AU Spam Act and UK PECR.</span>
            </span>
          </label>
          {formError && <p role="alert" className="rounded-2xl bg-danger-soft px-4 py-3 text-sm text-danger">{formError}</p>}
          <div className="flex justify-end gap-2">
            <Button type="button" variant="ghost" onClick={() => setModal("none")}>Cancel</Button>
            <Button type="submit" variant="primary" loading={submitting}>Add contact</Button>
          </div>
        </form>
      </Modal>

      {/* Import modal */}
      <Modal open={modal === "import"} onClose={() => setModal("none")} title="Import contacts" description="Bulk-add a list you already have consent for." size="lg">
        <form onSubmit={submitImport} className="space-y-5" noValidate>
          <div className="grid gap-5 sm:grid-cols-2">
            <Field label="CSV file" hint="Columns: name, wa_id, tags (tags ;-separated). First row = headers.">
              <input type="file" accept=".csv,text/csv" onChange={(e) => onCsvFile(e.target.files?.[0])}
                className="block w-full rounded-2xl border-2 border-line bg-card px-3 py-2 text-sm text-ink file:mr-3 file:rounded-full file:border-0 file:bg-subtle file:px-3 file:py-1.5 file:text-sm file:text-ink" aria-label="CSV file" />
            </Field>
            <Field label="Consent source" hint="Where did these contacts consent? Stored on every imported row.">
              <TextInput value={importSource} onChange={(e) => setImportSource(e.target.value)} placeholder="e.g. store signup sheet, Jul 2026" />
            </Field>
          </div>
          <Field label="Or paste CSV"><TextArea value={csv} onChange={(e) => setCsv(e.target.value)} placeholder={"name,wa_id,tags\nLiam O'Connor,61411222333,sydney;lead"} /></Field>
          <label className="flex min-h-[44px] items-start gap-3 text-sm text-ink">
            <Checkbox checked={importConsent} onChange={(e) => setImportConsent(e.target.checked)} className="mt-0.5" />
            <span>I confirm every contact in this file consented to WhatsApp messages from us.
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
          <div className="flex justify-end gap-2">
            <Button type="button" variant="ghost" onClick={() => setModal("none")}>Close</Button>
            <Button type="submit" variant="primary" loading={importing} disabled={!csv.trim() || !importConsent}>Import contacts</Button>
          </div>
        </form>
      </Modal>

      {/* Bulk add-tag modal */}
      <Modal open={bulkTagOpen} onClose={() => setBulkTagOpen(false)} title="Add a tag" description={`Applied to ${selected.size} selected contact${selected.size === 1 ? "" : "s"}.`} size="sm">
        <form onSubmit={(e) => { e.preventDefault(); if (bulkTag.trim()) runBulk("add_tag", bulkTag.trim()); }} className="space-y-4">
          <Field label="Tag">
            <TextInput value={bulkTag} onChange={(e) => setBulkTag(e.target.value)} placeholder="e.g. sydney, vip" autoFocus list="tag-suggestions" />
            <datalist id="tag-suggestions">{allTags.map((t) => <option key={t} value={t} />)}</datalist>
          </Field>
          <div className="flex justify-end gap-2">
            <Button type="button" variant="ghost" onClick={() => setBulkTagOpen(false)}>Cancel</Button>
            <Button type="submit" variant="primary" loading={bulkBusy} disabled={!bulkTag.trim()}>Add tag</Button>
          </div>
        </form>
      </Modal>

      {/* Opt-in evidence modal */}
      <Modal open={!!optInTarget} onClose={() => setOptInTarget(null)} title={optInTarget ? `Record opt-in for ${optInTarget.name}` : "Record opt-in"} description="How did they consent? This becomes your legal evidence." size="sm">
        <form onSubmit={(e) => { e.preventDefault(); confirmOptIn(); }} className="space-y-4">
          <Field label="Consent source"><TextInput value={optInSource} onChange={(e) => setOptInSource(e.target.value)} placeholder="e.g. phone call 2026-07-16, website form, SMS reply YES" autoFocus aria-label="Consent source" /></Field>
          <div className="flex justify-end gap-2">
            <Button type="button" variant="ghost" onClick={() => setOptInTarget(null)}>Cancel</Button>
            <Button type="submit" variant="primary" loading={optInBusy} disabled={!optInSource.trim()}>Record opt-in</Button>
          </div>
        </form>
      </Modal>

      <ConfirmDialog open={!!optOutTarget} onClose={() => setOptOutTarget(null)} onConfirm={confirmOptOut} loading={optOutBusy}
        title="Opt this contact out?" confirmLabel="Opt out"
        message={optOutTarget ? (<><b className="text-ink">{optOutTarget.name}</b> will stop receiving campaigns immediately and be excluded from every audience. You can record a fresh opt-in later if they consent again.</>) : null} />

      <ConfirmDialog open={bulkOptOutOpen} onClose={() => setBulkOptOutOpen(false)} onConfirm={() => runBulk("opt_out")} loading={bulkBusy}
        title={`Opt out ${selected.size} contact${selected.size === 1 ? "" : "s"}?`} confirmLabel="Opt out"
        message={<>They will all stop receiving campaigns immediately and be excluded from every audience. Each opt-out is recorded in the consent log.</>} />

      <ConfirmDialog open={!!deleteTarget} onClose={() => setDeleteTarget(null)} onConfirm={confirmDelete} loading={deletingDetail}
        title="Delete this contact?" confirmLabel="Delete"
        message={deleteTarget ? (<>Permanently removes <b className="text-ink">{deleteTarget.name}</b>, their messages, conversation, and consent history. This can't be undone — opt-out instead if you only want to stop messaging them.</>) : null} />

      {/* Detail drawer */}
      <Drawer open={detailId != null} onClose={() => setDetailId(null)} title={detail ? detail.name : "Contact"}
        subtitle={detail ? <span className="tabular font-mono text-xs">+{detail.wa_id}</span> : undefined}
        footer={detail && !editing ? (
          <div className="flex items-center justify-between gap-2">
            <Button variant="ghost" onClick={() => setDeleteTarget(detail)} className="!text-danger">Delete</Button>
            <div className="flex gap-2">
              <Button variant="secondary" onClick={openEdit}>Edit</Button>
              {detail.opt_in_status === "opted_in" ? (
                <Link href={`/inbox?contact=${detail.id}`}><Button variant="primary">Open chat</Button></Link>
              ) : (
                <Button variant="primary" onClick={() => { setOptInTarget(detail); setOptInSource(""); }}>Record opt-in</Button>
              )}
            </div>
          </div>
        ) : undefined}>
        {detailErr ? (
          <ErrorRetry message={detailErr} onRetry={() => detailId && refreshDetail(detailId)} />
        ) : !detail ? (
          <div className="flex justify-center py-10 text-ink-muted"><Spinner /></div>
        ) : editing ? (
          <form onSubmit={(e) => { e.preventDefault(); saveEdit(); }} className="space-y-4">
            <Field label="Name"><TextInput value={editName} onChange={(e) => setEditName(e.target.value)} required autoFocus /></Field>
            <Field label="WhatsApp number" hint="Digits only, full international format."><TextInput value={editWaId} onChange={(e) => setEditWaId(e.target.value)} inputMode="tel" required /></Field>
            <Field label="Tags" hint="Comma-separated"><TextInput value={editTags} onChange={(e) => setEditTags(e.target.value)} placeholder="customer, sydney" /></Field>
            <div className="flex justify-end gap-2">
              <Button type="button" variant="ghost" onClick={() => setEditing(false)}>Cancel</Button>
              <Button type="submit" variant="primary" loading={savingEdit} disabled={!editName || !editWaId}>Save</Button>
            </div>
          </form>
        ) : (
          <div className="space-y-6">
            <div className="flex flex-wrap items-center gap-2">
              <Badge variant={optInBadge[detail.opt_in_status].variant}>{optInBadge[detail.opt_in_status].label}</Badge>
              {detail.window_open ? <Badge variant="success">Can message freely</Badge> : <Badge variant="default">Template only</Badge>}
              {detail.opt_in_status === "opted_in" && (
                <button onClick={() => setOptOutTarget(detail)} className="readout ml-auto rounded-full px-2.5 py-1 text-ink-muted hover:bg-hovered hover:text-danger">Opt out</button>
              )}
            </div>
            <div>
              <p className="readout mb-2 text-ink-muted">Tags</p>
              {detail.tags.length === 0 ? <p className="text-sm text-ink-muted">No tags yet.</p> : <div className="flex flex-wrap gap-1.5">{detail.tags.map((t) => <Badge key={t}>{t}</Badge>)}</div>}
            </div>
            <div>
              <p className="readout mb-3 text-ink-muted">Consent history</p>
              {detail.consent_events.length === 0 ? <p className="text-sm text-ink-muted">No recorded consent events.</p> : (
                <ol className="relative space-y-4 border-l-2 border-line pl-5">
                  {detail.consent_events.map((ev) => (
                    <li key={ev.id} className="relative">
                      <span aria-hidden className={`absolute -left-[27px] top-1 size-3 rounded-full ring-4 ring-card ${ev.event === "opted_in" ? "bg-success" : "bg-danger"}`} />
                      <p className="text-sm font-semibold text-ink">{ev.event === "opted_in" ? "Opted in" : "Opted out"}</p>
                      {ev.source && <p className="text-xs text-ink-secondary">{ev.source}</p>}
                      <p className="tabular mt-0.5 font-mono text-[11px] text-ink-muted">{fmtDate(ev.created_at)}</p>
                    </li>
                  ))}
                </ol>
              )}
            </div>
            <div>
              <div className="mb-3 flex items-center justify-between">
                <p className="readout text-ink-muted">Recent messages</p>
                <Link href={`/inbox?contact=${detail.id}`} className="readout text-accent-strong hover:underline">Open chat →</Link>
              </div>
              {detail.recent_messages.length === 0 ? <p className="text-sm text-ink-muted">No messages yet.</p> : (
                <div className="space-y-2">
                  {detail.recent_messages.slice(-6).map((m) => (
                    <div key={m.id} className={`max-w-[85%] rounded-2xl px-3 py-2 text-sm ${m.direction === "inbound" ? "bg-subtle text-ink" : "ml-auto bg-wa-out text-ink"}`}>
                      <p className="whitespace-pre-wrap break-words">{m.body}</p>
                      <p className="tabular mt-1 font-mono text-[10px] text-ink-muted">{fmtDate(m.created_at)}{m.direction === "outbound" ? ` · ${m.status}` : ""}</p>
                    </div>
                  ))}
                </div>
              )}
            </div>
            <p className="readout text-ink-muted">Added {fmtDate(detail.created_at)}</p>
          </div>
        )}
      </Drawer>
    </div>
  );
}

function StatFilter({ label, value, hint, tone = "default", active, onClick }: {
  label: string; value: number; hint?: string; tone?: "default" | "success" | "warning" | "accent"; active: boolean; onClick: () => void;
}) {
  const toneText: Record<string, string> = { default: "text-ink", success: "text-success", warning: "text-warning", accent: "text-accent-strong" };
  return (
    <button onClick={onClick} aria-pressed={active}
      className={`springy shadow-candy rounded-3xl border bg-card px-5 py-4 text-left ${active ? "border-accent ring-2 ring-accent/30" : "border-line hover:border-line-strong"}`}>
      <p className="readout text-ink-muted">{label}</p>
      <p className={`tabular mt-1.5 font-[family-name:var(--font-display)] text-3xl font-bold ${toneText[tone]}`}>{value}</p>
      <p className="tabular mt-0.5 font-mono text-[11px] text-ink-muted">{hint ?? (active ? "Filtering" : "Tap to filter")}</p>
    </button>
  );
}
