# Contacts / CRM — Competitive Research & Product Spec

*Sandesh's contacts module. Compiled 2026-07-17 from a teardown of Wati, AiSensy, Interakt, Gallabox, Zoko, SleekFlow, Respond.io, Trengo, DoubleTick, charles, Bird, DelightChat + WhatsApp/GDPR/DPDP/AU-Spam/UK-PECR consent rules.*

## 1. Market read

Two archetypes: **CRM-first** (Respond.io, SleekFlow, Bird, Interakt — lifecycle stages, typed custom fields, dynamic auto-updating segments with a real `field→operator→value` rule builder) and **broadcast-first** (AiSensy, Zoko, DelightChat, charles — contacts as a list to slice, tags + Shopify data). The premium signal is the **dynamic rule-based segment + typed attributes + consent-evidence timeline**. The sellable wedge nobody does well is **first-class consent evidence** (source + timestamp + proof shown inline) — a WhatsApp/AU-Spam/UK-PECR/GDPR/DPDP necessity, not a nicety.

## 2. Feature matrix — table-stakes vs differentiators

| Area | Table-stakes | Differentiator (premium) |
|---|---|---|
| **Table** | Row view, checkboxes, core columns, search, pagination | Column chooser + drag-reorder, avatars, density toggle, opt-in & stage pills as columns |
| **Filtering** | Tag/date/field/event filters | AND/OR condition groups, attribute-to-attribute compare, campaign-membership + has-conversation filters, **save-as-segment** |
| **Segments** | Named saved segments w/ live counts | **Dynamic auto-updating `field→operator→value` builder**; one predictive/AI segment |
| **Bulk** | Tag/delete/export/broadcast on selection | Select-all-matching-filter across pages; bulk opt-out/assign/stage/add-to-segment; async results |
| **Detail** | Side drawer + full page, inline edit, notes | Unified timeline (chat+campaign+order+events), **consent panel**, CTWA source block |
| **Attributes** | User-defined fields in filters + personalization | **Typed fields** (text/number/date/bool/select) driving operators + widgets |
| **Import/Export** | CSV map + filtered export | Validation/dedup/results log, **consent attestation on import**, bi-dir CRM/Shopify sync |
| **Consent** | Opt-in status, STOP auto-opt-out, footer link | **Append-only consent-evidence ledger: source+timestamp+method, inline timeline, blocklist, auto-exclude from sends** |
| **Lifecycle** | Tags + owner | Distinct **stages** (Respond.io-style), source attribution incl. **CTWA**, transparent scoring |

## 3. What Sandesh already ships (verified 2026-07-17)

The contacts module is already built to the premium bar:
- **Table + mobile cards** — multi-select checkboxes, stat-filter tiles (All / Opted in / Can message now / No consent), search, consent tabs, tag filter, sort.
- **Bulk action bar** — add tag, opt out (confirmed), export, clear; operates on `params[:op]`.
- **Detail drawer** — status pills, tags, **consent history timeline** (event · source · timestamp), **recent message history**, inline edit, delete (guarded), open-chat.
- **Add + CSV import** — with **consent attestation** at import (source captured per batch) + per-row skip/error results.
- **CSV export** (filtered / selected / all).
- **Consent-evidence backend** — every transition logged to an **append-only `consent_events` ledger** (`Contact after_save`), covering manual entry, import, bulk, and STOP-reply opt-outs. This is the market's #1 gap — already done.
- Backend endpoints: index, show (consent_events + recent_messages), create, update, destroy, bulk, opt_in, opt_out, import.

**This already satisfies most table-stakes AND the consent-evidence differentiator** — the strongest sellable feature the research names.

## 4. Genuine gaps (premium roadmap, ROI order)

1. **Saved dynamic segments** — the #1 premium marker. Make the filter bar and segment builder the *same* rule component (`include_tags` / `exclude_tags` / consent), auto-updating with live counts, one-click to filter the table **and** usable as a campaign audience (connects Contacts → Campaigns). Currently campaigns pick raw tags; segments would upgrade that.
2. **Source attribution incl. CTWA** — capture Meta's referral object on first inbound (`source_id`/ad name, `ctwa_clid`), store on the contact, show a "Came from: [Ad]" block + filter by source. Needs live CTWA data.
3. **Typed custom attributes** — field registry (text/number/date/bool/select) driving operators + input widgets, usable in filters/segments/personalization.
4. **Lifecycle stages** — distinct construct (New Lead → Hot → Customer → Lost), auto-assigned on first message, filterable.
5. **Select-all-matching-filter across pages** + bulk assign/stage.

## 5. Packaging

Don't charge for contact *count* — make the contacts DB unlimited (MAC billing isn't the WhatsApp-tool norm; they bill on seats + tier + Meta pass-through). Gate the premium capabilities: **dynamic segments (count), typed/unlimited custom attributes, bi-dir CRM/Shopify sync, consent-evidence audit export, predictive/AI segments, API/webhook sync**. Fair to buyers, still monetizes the premium CRM surface.

Sources: full URL list in the research transcript — Wati, AiSensy, Interakt, Gallabox, Zoho/Zoko, SleekFlow, Respond.io, Trengo, DoubleTick, charles, Bird, DelightChat docs + WhatsApp/HubSpot/Infobip consent & CTWA documentation.
