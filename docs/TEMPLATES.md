# Templates — Competitive Research & Product Spec

*Sandesh's template module, designed as a sellable, premium builder. Compiled 2026-07-17 from a teardown of AiSensy, Wati, Interakt, DoubleTick, Gallabox, Zoko, SleekFlow, Respond.io, Trengo, Bird + Meta's own template rules.*

## 1. What the module is

A template = a **Meta-approved reusable message** with up to 4 components: **Header → Body → Footer → Buttons** (only Body required). The manager stitches three surfaces:
1. **Builder** — compose components + variables + live preview
2. **Approval/lifecycle engine** — submit → Meta review → status/quality → edit/resubmit
3. **Library/gallery** — pre-built starting points (the onboarding + selling hook)

Winning products make the builder feel like a design tool, hide Meta's rules as inline guardrails (not post-hoc rejections), and use the library to get a brand-new account sending within minutes.

## 2. Feature matrix — table-stakes vs differentiators

| Area | Table-stakes | Differentiator (premium) |
|---|---|---|
| **Builder** | Multi-section component builder, live phone preview, add/remove components | Preview *fidelity* (real markdown/media/buttons), text-only express lane |
| **Char meters** | Enforce limits: body 1024, footer 60, header 60, button 25 | Live countdown meters that turn red at limit |
| **Variables** | `{{1}}` placeholders, mandatory sample values | **Named variables** (Meta now enforcing), variable table (name·attribute·sample·fallback), consecutive-variable lint |
| **Categories** | 3 categories at creation | Inline rule + examples per category, mis-category lint, **live per-message cost hint**, Meta-reclassification warning |
| **Library** | Some pre-built samples, "use this" | Large use-case+industry-tagged gallery, fast-approval halo, **AI generator** (prompt+tone→3 variants) |
| **Approval** | Submit→pending→approved/rejected, read-only while pending | Plain-language rejection reasons + fixes, webhook-push status, common-rejection guidance pre-submit |
| **Lifecycle** | List + filter, duplicate, edit=re-approval | Multi-language variants grouped, **per-template quality (green/yellow/red)** in-app, per-template analytics |
| **Buttons** | Quick-reply (3), URL, phone | Dynamic URL suffix, copy-code/OTP, catalog, Flows |
| **Advanced 2026** | — | Carousel (10 cards, synced ratio), LTO/coupon, catalog, Flows — the premium tier |

## 3. What Sandesh shipped (2026-07-17)

**Backend (`apps/api`):**
- **Full component model** — `header_type` (none/text/image/video/document) + `header_text`, `footer_text`, `buttons` (jsonb: quick_reply/url/phone), `sample_values`, `quality_rating`.
- **Compliance validations** — component char limits (body 1024, footer/header 60, button 25); button rules (≤10, URL needs link, Call needs phone); marketing opt-out accepted in **body, footer, or a Stop quick-reply button**.
- **Library** — 8 curated starters by use-case (`Templates::LIBRARY`), `GET /library`. One-click "Use this" prefills the builder.
- **Lifecycle** — `duplicate` (clone as draft, unique name), `resubmit` (rejected/draft → pending, clears reason). List `index` filters by `status`, `category`, and `q` search.
- 63 RSpec examples green.

**Frontend (`apps/web`):**
- **Two-pane builder** — component stack (name, category cards with rules, header type, body + char meter, sample-values table, footer, buttons editor) + **persistent high-fidelity phone preview** (`components/phone-preview.tsx` renders header media/text + resolved body + footer + tappable button rows).
- **Starter gallery** — horizontal use-case cards, "Use this" → prefilled builder.
- **Filterable list** — search + status + category, cards with status + per-template quality badge, Duplicate/Resubmit actions.
- **Guardrail panel** — pre-submit warnings (missing opt-out, missing samples), disables submit until fixed.

## 4. Roadmap (premium tier, ROI order)

1. **AI template generator** (prompt + tone + brand → 3 variants) — #1 onboarding/conversion lever, trending to table-stakes.
2. **Per-template quality dashboard** — real Meta green/yellow/red + pause/disable + engagement, so users never open Business Manager.
3. **Carousel builder** (10 cards, synced aspect ratio) + **Flows/Forms** — the two most-marketed premium tiers.
4. **LTO / coupon / catalog** templates.
5. **Named variables** migration (Meta enforcing) + dynamic URL suffix buttons.
6. **Webhook-driven real-time status** (approve/reject push) instead of poll.

## 5. Packaging

Free unlimited template creation + basic builder + starter library on every plan (activation, removes friction). Gate behind Growth/Pro: **AI generation, carousel/LTO/catalog/Flows, per-template analytics/quality dashboard, multi-number management** — mirrors where the market draws the line while keeping "free templates" true.

Sources: full URL list in the research transcript — AiSensy, Wati, Interakt, DoubleTick, Gallabox, SleekFlow, Respond.io, Trengo, Bird docs + Meta template/pricing/quality-rating documentation.
