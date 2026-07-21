// Local-only autosave for the multi-step campaign builder.
//
// The wizard spans five steps and routinely sends you elsewhere mid-flow ("create a
// template first", "go tag some contacts"), so losing the form on unmount is a real
// papercut. This is deliberately client-side: a server-side draft would need a new
// campaign status + cleanup semantics for what is really just navigation recovery.
//
// One draft slot, last edit wins. Stamped with the owner's email so a shared browser
// never restores one account's audience tags into another's session (clearSession()
// drops it on sign-out too).

const DRAFT_KEY = "sandesh.campaign_draft";
const MAX_AGE_MS = 7 * 24 * 60 * 60 * 1000;

export interface CampaignDraft {
  step: number;
  name: string;
  templateId: string;
  includeTags: string[];
  excludeTags: string[];
  values: string[];
  scheduleMode: "now" | "later";
  scheduledAt: string;
}

interface StoredDraft {
  owner: string;
  savedAt: number;
  draft: CampaignDraft;
}

export const EMPTY_DRAFT: CampaignDraft = {
  step: 0,
  name: "",
  templateId: "",
  includeTags: [],
  excludeTags: [],
  values: [],
  scheduleMode: "now",
  scheduledAt: "",
};

/** Nothing worth restoring — don't overwrite a real draft with a pristine form. */
export function isBlankDraft(d: CampaignDraft): boolean {
  return (
    !d.name.trim() &&
    !d.templateId &&
    d.includeTags.length === 0 &&
    d.excludeTags.length === 0 &&
    d.values.every((v) => !v.trim()) &&
    d.scheduleMode === "now" &&
    !d.scheduledAt
  );
}

export function saveCampaignDraft(owner: string, draft: CampaignDraft) {
  if (typeof window === "undefined") return;
  if (isBlankDraft(draft)) return clearCampaignDraft();
  const payload: StoredDraft = { owner, savedAt: Date.now(), draft };
  try {
    localStorage.setItem(DRAFT_KEY, JSON.stringify(payload));
  } catch {
    // Quota or private-mode failure — autosave is a convenience, never block the form.
  }
}

export function clearCampaignDraft() {
  if (typeof window === "undefined") return;
  localStorage.removeItem(DRAFT_KEY);
}

/** Returns the stored draft only if it belongs to `owner` and hasn't gone stale. */
export function loadCampaignDraft(owner: string): { draft: CampaignDraft; savedAt: number } | null {
  if (typeof window === "undefined") return null;
  const raw = localStorage.getItem(DRAFT_KEY);
  if (!raw) return null;

  let stored: StoredDraft;
  try {
    stored = JSON.parse(raw);
  } catch {
    clearCampaignDraft();
    return null;
  }

  const d = stored?.draft;
  const shapeOk =
    stored?.owner === owner &&
    typeof stored.savedAt === "number" &&
    d &&
    typeof d.name === "string" &&
    typeof d.templateId === "string" &&
    Array.isArray(d.includeTags) &&
    Array.isArray(d.excludeTags) &&
    Array.isArray(d.values);

  if (!shapeOk || Date.now() - stored.savedAt > MAX_AGE_MS) {
    if (stored?.owner === owner) clearCampaignDraft();
    return null;
  }

  return {
    savedAt: stored.savedAt,
    draft: {
      ...EMPTY_DRAFT,
      ...d,
      step: Number.isInteger(d.step) ? d.step : 0,
      scheduleMode: d.scheduleMode === "later" ? "later" : "now",
      scheduledAt: typeof d.scheduledAt === "string" ? d.scheduledAt : "",
    },
  };
}

/**
 * A draft is a snapshot of a world that may have moved on: the template could have been
 * deleted or un-approved, tags may no longer exist on any contact, a scheduled time may
 * now be in the past. Drop whatever no longer holds and rewind to the earliest step the
 * user has to revisit — a silent restore into an invalid state just leaves "Continue"
 * mysteriously disabled with no explanation.
 */
export function reconcileDraft(
  draft: CampaignDraft,
  world: { approvedTemplateIds: string[]; availableTags: string[]; variableCount: number | null; now: number },
): { draft: CampaignDraft; dropped: string[] } {
  const dropped: string[] = [];
  const next: CampaignDraft = { ...draft };
  let rewindTo = Number.POSITIVE_INFINITY;

  if (next.templateId && !world.approvedTemplateIds.includes(next.templateId)) {
    next.templateId = "";
    next.values = [];
    dropped.push("the template you picked is no longer approved");
    rewindTo = 0;
  } else if (world.variableCount !== null) {
    // Template edits can change the variable count under a saved draft.
    next.values = Array.from({ length: world.variableCount }, (_, i) => next.values[i] ?? "");
  }

  const known = new Set(world.availableTags);
  const keptInclude = next.includeTags.filter((t) => known.has(t));
  const keptExclude = next.excludeTags.filter((t) => known.has(t));
  if (keptInclude.length !== next.includeTags.length || keptExclude.length !== next.excludeTags.length) {
    next.includeTags = keptInclude;
    next.excludeTags = keptExclude;
    dropped.push("some audience tags no longer match any contact");
    rewindTo = Math.min(rewindTo, 1);
  }

  if (next.scheduleMode === "later") {
    const at = Date.parse(next.scheduledAt);
    if (Number.isNaN(at) || at <= world.now) {
      next.scheduleMode = "now";
      next.scheduledAt = "";
      dropped.push("the send time you chose is in the past");
      rewindTo = Math.min(rewindTo, 3);
    }
  }

  next.step = Math.max(0, Math.min(next.step, rewindTo));
  return { draft: next, dropped };
}
