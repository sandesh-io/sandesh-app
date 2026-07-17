# Campaigns — Competitive Research & Product Spec

*Sandesh's campaign module, designed to be the headline sellable feature. Compiled 2026-07-17 from a competitive teardown of AiSensy, Wati, Interakt, DoubleTick, Gallabox, Zoko, SleekFlow, Respond.io, Trengo, charles, Bird.*

## 1. Why campaigns are the product

Campaigns/broadcast is the **hero feature** of every WhatsApp-marketing SaaS — AiSensy leads with "Send Bulk Broadcasts to Lakhs in One Click." It's not a sub-feature; it's what the sale is about. Two market archetypes:

- **India/SEA volume-blasters** (AiSensy, Wati, Interakt, DoubleTick) — tag filters, prepaid wallet, real-time delivered/read tiles, retarget-on-outcome. Cheap, fast, high-volume. **This is Sandesh's sellable core** for the AU/UK/Nepal market.
- **D2C revenue engines** (charles, Zoko, SleekFlow, Bird) — Shopify/journey builders, revenue-per-recipient, A/B testing, send-time optimization. Higher ACV.

The premium feel the volume-blasters mostly lack, and where Sandesh wins: **(1) cost transparency before send, (2) compliance guardrails baked into the UI, (3) retarget-on-outcome.**

## 2. Builder UX — the consensus pattern

A short **linear wizard (3–6 steps)**, never a mega-form. Best reference = SleekFlow: Name → Template → Audience → Personalize → Schedule → Review, with:

- **Live WhatsApp phone mockup** on every step (header, body, buttons) — now table-stakes; without it a tool reads as amateur.
- **Send test message** before publish — table-stakes.
- **Save-as-draft** at any step — universal.
- **Sticky footer**: running audience count + estimated cost.

## 3. Feature matrix — table-stakes vs differentiators

| Area | Table-stakes | Differentiator (premium) |
|---|---|---|
| **Builder** | Linear wizard, live phone preview, test send, draft | Persistent preview on every step |
| **Audience** | Tags, attribute filters, CSV, saved segments, subscriber gate | Exclude lists + dedup surfaced clearly, behavioral/purchase filters, dynamic/AI segments |
| **Scheduling** | Send now / schedule later, 2-month horizon | Send-time optimization (Bird), per-recipient timezone (nobody does it), drip sequences, custom throttling (Respond.io sells it) |
| **Personalization** | Variable→attribute mapping, media headers, buttons | Fallback per variable (prevents Meta rejects), dynamic URL suffixes, carousel |
| **A/B testing** | — | 2–8 variants, WhatsApp read-rate winning metric, split slider (Bird) — most India tools lack it entirely |
| **Analytics** | Sent/Delivered/Read/Replied/Failed tiles, per-recipient table + error reasons, CSV export | Button/link CTR, conversion goals (Interakt), **revenue-per-recipient** (charles), spend-by-category |
| **Cost** | Prepaid wallet, balance gate, per-category price display | **Pre-send cost estimate** (Interakt is the only one doing it well — high trust signal) |
| **Compliance** | Approved-template gating, opt-in/subscriber gate, STOP handling | Quality-rating chip blocks publish (SleekFlow), capacity-vs-audience bar, frequency-cap warning, US-marketing-pause block |
| **Lifecycle** | Draft, duplicate, cancel scheduled | **Pause/resume a live send** (AiSensy has it, Respond.io doesn't), calendar view |
| **Retargeting** | — | One-click "message everyone who didn't read" from a prior campaign's outcome |

## 4. Build priority (ROI order)

1. **Pre-send cost estimate** — cheap, huge trust signal. ✅ shipped
2. **Compliance guardrail panel** — quality chip, capacity bar, frequency-cap warning. (partial)
3. **Retarget-on-outcome** — easy demo, high perceived value. (roadmap)
4. **Bird-style A/B testing** — read-rate winner. (roadmap)
5. **Revenue attribution / RPR** — needs commerce data. (roadmap)
6. **Drip / journey sequences** — separate surface. (roadmap)
7. **Send-time optimization + per-recipient timezone** — genuinely underserved. (roadmap)
8. **Pause/resume + custom throttling** — monetizable add-ons. ✅ pause/resume shipped

## 5. What Sandesh shipped (2026-07-17)

**Backend (`apps/api`):**
- **Multi-tag segmentation** — `audience_tags` (match ANY) + `exclude_tags`, opted-in only. `Campaign#audience` uses Postgres array overlap (`&&`).
- **Scheduling** — `scheduled_at`; future → `status: scheduled`; `ScheduledCampaignDispatchJob` GoodJob cron (every minute) launches due campaigns.
- **Pre-send cost estimate** — `POST /v1/campaigns/estimate` returns audience count + sample + `estimated_cost_cents`, non-persisting (live in the wizard). Priced **per-recipient by market** (AU/GB/NP/DEFAULT × category) from the effective-dated `message_rates` deck. Money = integer minor units, rounded up (finance discipline).
- **Lifecycle** — `pause` (halts in-flight send via `CampaignSendJob` status guard), `resume` (re-queues only unsent audience), `cancel`, `duplicate` (clone as draft). State machine: `draft → scheduled → sending → (paused ⇄ sending) → completed | canceled | failed`.
- **Rate deck** — `message_rates` (category × market × effective_from, `price_micros`), seeded with approximate Meta rates. Resale markup + wallet hold/capture = next phase (mirror AI Dialer margin pattern).

**Frontend (`apps/web`):** multi-step wizard (Template → Audience → Personalize → Schedule → Review) with persistent phone preview, live audience+cost footer, compliance review panel; premium campaign list with lifecycle actions; analytics detail with funnel + per-recipient table.

## 6. Rate deck (seeded — approximate, effective 2026-01-01)

| Market | Marketing | Utility | Auth (USD/msg) |
|---|---|---|---|
| AU (+61) | $0.0616 | $0.028 | $0.028 |
| GB (+44) | $0.0490 | $0.020 | $0.020 |
| NP (+977) | $0.0732 | $0.0113 | $0.0113 |
| DEFAULT | $0.0500 | $0.020 | $0.020 |

Stored as `price_micros` (USD millionths). **Verify against Meta's live rate card before billing real money** — these are planning figures; the deck is effective-dated so a rate change appends a row rather than mutating history.

## 7. Packaging (recommendation)

Two orthogonal revenue streams — never make upgrading a plan feel like paying twice for messages:
1. **Platform subscription** (seats + features) — basic broadcast + segmentation + core analytics on *every* paid tier (the hook).
2. **Prepaid message wallet** — Meta cost pass-through at a markup, separate from the plan.

**Gate behind Growth/Pro:** A/B testing, send-time optimization, drip sequences, custom throttling, revenue attribution, per-recipient timezone.

Sources: full URL list in the research transcript — AiSensy, Wati, Interakt, DoubleTick, Gallabox, Zoko, SleekFlow, Respond.io, Trengo, charles, Bird docs + Meta messaging-limits/pricing.
