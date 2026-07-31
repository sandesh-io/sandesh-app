# Sandesh — WhatsApp Marketing Product Research

*Compiled 2026-07-16 from Meta docs + industry sources (URLs inline). Two parallel research passes: platform facts + market landscape.*

---

## 1. The core problem, and why the fix is the official API

**Why normal WhatsApp gets blocked for marketing.** The consumer app and the free WhatsApp Business app prohibit bulk, automated, non-personal messaging. Meta detects it via send velocity to non-contacts, block/spam-report rates, protocol fingerprinting, and (new in 2026) unanswered-message tracking — messages with no reply in 48h count against the account. Broadcast lists cap at ~256 and only reach people who saved your number.

**Unofficial APIs are not a product foundation.** whatsapp-web.js, Baileys, WPPConnect, WAHA, Evolution API, and hosted bridges (green-api, Wassenger-style) all impersonate the WhatsApp Web client. Facts:

- ~68% of surveyed Indian businesses on unofficial automation hit ≥1 ban within 12 months; proactive-outbound bots 15–30%/12mo
- Deployments commonly banned in 2–8 weeks; every WhatsApp protocol update lets Meta sweep old-protocol connections at once
- Supply-chain risk: malicious Baileys fork `lotusbail` on npm (56k+ downloads to Dec 2025) stole auth tokens and backdoored accounts
- Ban = number confiscated with chat history; a SaaS built on this can die platform-wide overnight — existential risk, not incremental

**The durable base: WhatsApp Business Platform (Cloud API).** Meta's official API. Marketing explicitly allowed via approved templates to opted-in audiences. Wati, AiSensy, Interakt, and every serious player build here. On-Premises API is dead (sunset Oct 23, 2025) — Cloud API is the only API.

## 2. Platform facts (mid-2026)

### Onboarding
- Business Portfolio → WABA → business phone number → display name → templates. Direct via Meta developer console, or Embedded Signup (v4 current, requires Facebook Login for Businesses; v2 dies Oct 15, 2026 — reconfirmed 2026-07-31) via a BSP/Tech Provider. ES returns WABA ID + phone number ID + an exchangeable code, swapped server-side for a **business integration system user token** (BISU — scoped per onboarded customer, not the same as a plain system user token).
- No business verification needed to start (250 uniques/24h unverified). Verification (registration cert, PAN, 2–5 business days) unlocks higher tiers + green tick eligibility.
- **Nepal can register.** +977 numbers supported, Nepali company docs accepted. Local resellers exist (duochat, FBIP, EasyBulk) but presence is thin — market essentially open.
- Phone number must NOT be active on consumer/Business app (delete first).
- Tech Provider route (to onboard *other* businesses — the SaaS play): **Business Verification + App Review** (Advanced Access to `whatsapp_business_messaging` + `whatsapp_business_management`) → **10 new customers per rolling 7 days** by default, raised through demonstrated API usage. Re-verified 2026-07-31; the earlier "+ Access Verification → 200 per 7 days" reading did not reconfirm — Access Verification appears nowhere in Meta's current Tech Provider flow. Full runbook + live URLs: [TECH_PROVIDER.md](TECH_PROVIDER.md).

### Pricing (per-message model since Jul 1, 2025)
- Charged **per delivered template message**, by category × recipient country. Cloud API itself is free.
- **Free:** service (customer-initiated) conversations; free-form messages inside the 24h customer-service window (CSW); utility templates inside open CSW; everything inside the 72h Click-to-WhatsApp-ad Free Entry Point window.
- **Marketing templates: always charged**, no volume discounts. Utility/auth get volume tiers (up to ~25% off).
- **Nepal (+977):** currently "Rest of Asia Pacific" — **marketing ~$0.0732, utility ~$0.0113, auth ~$0.0113**/msg. Standalone Nepal rate card lands **Oct 1, 2026** (lower utility/auth; figures published ~Sep 1, 2026).
- **India:** marketing ₹0.8631 (~$0.0107) + 18% GST; INR billing since Jan 1, 2026. India is ~7× cheaper than Nepal for marketing.
- 10k marketing msgs/month to Nepali numbers ≈ **$732 Meta fees** (dwarfs any platform fee). To Indian numbers ≈ $105.

### Anti-block system (what "not getting blocked" actually means)
- **Messaging tiers** (unique customers/24h): 250 unverified → 1K → (10K → 100K being collapsed: verified businesses jump straight to 100K, rollout completes Q2 2026) → unlimited. Tier checks every 6h; limits now portfolio-level.
- **Quality rating** Green/Yellow/Red per number, driven by blocks, spam reports, engagement. Yellow freezes tier growth, Red cuts limits. Templates individually get paused on repeated negative feedback (3h → 6h → disabled).
- **Per-user frequency cap:** Meta caps marketing templates a user receives per day across ALL businesses (~2/day observed); over-cap sends fail with error 131049.
- **US marketing pause still in effect** (since Apr 1, 2025): no marketing templates to +1 US numbers. No other country paused.
- **Pacing (Dec 2025–Feb 2026):** large campaign sends get batched; Meta watches early feedback and may drop the remainder — hits new accounts/sudden blasts hardest. Warm up gradually.
- **Opt-in required** before any business-initiated template; method flexible but must be documented. Enforcement is via quality signals.

### Rules of the road
- Business-initiated messages outside the 24h window = **approved templates only** (MARKETING / UTILITY / AUTHENTICATION categories; ML review, minutes–24h).
- Inbound customer message opens a 24h CSW → free-form messages allowed (and free).
- **CSW is scoped per (business phone number, customer) pair** — verified 2026-07-30 against Meta's send-messages doc: "When a WhatsApp user messages you or calls you, a 24-hour timer called a customer service window starts… messages or calls again before the timer expires, the timer resets." Each number×customer pairing runs its own independent timer; a WABA-level or business-level window does not exist. Calls open/refresh it too (Calling API events — not ingested yet, issue #44). This scoping is why Sandesh keys conversations and the window per `phone_number` (see [MULTI_NUMBER.md](MULTI_NUMBER.md)).
- **Number capacity:** a new WABA registers **2** phone numbers; **20** after business verification (or on reaching a 2K messaging limit). Templates are **per-WABA** — going past 20 numbers means a second WABA and a fragmented template library. Per-member-number products are therefore post-verification, ≤20-member features.
- Interactive: reply buttons (3), lists (10), CTA-URL, catalog/product messages, **WhatsApp Flows** (native in-chat multi-screen forms — bookings, KYC, checkout; 3–5× completion claimed).
- **General-purpose AI chatbot ban since Jan 15, 2026** (ChatGPT/Copilot/Perplexity exited). Business-task bots (support, order status, booking) fully allowed — a Sandesh AI-agent feature is fine if business-scoped.
- **Calling API is GA** (per-minute, 6-second increments). **MM Lite API** = parallel marketing send path with ads-style delivery optimization (+9–30% delivery claimed), same price; industry expects it to become the marketing path.
- **BSUID/usernames rolling out H2 2026** — store BSUID alongside phone number in the CRM schema.

### Developer facts
- Graph API **v25.0** current (v26 ~Sep 2026). `POST graph.facebook.com/v25.0/{phone_number_id}/messages`.
- Free **test number**: messages to 5 verified recipients, zero cost — perfect for this POC's live mode. Connection walkthrough: [GO_LIVE.md](GO_LIVE.md).
- One HTTPS webhook per app (verify-token handshake): statuses (sent/delivered/read/failed) + inbound messages. Answer 200 fast.

## 3. Competitive landscape

| Product | Price | Markup on Meta | Notes |
|---|---|---|---|
| AiSensy | ₹0 free plan; paid from ₹1,500/mo | none | India cost leader, 150k+ businesses |
| Wati | ₹2,499–16,999/mo | ~20% | premium SMB, global |
| Interakt | ~₹2,757/mo | per-msg margin | Jio-backed, Shopify SMB India |
| DoubleTick | ~₹2,500/mo | — | mobile-first sales CRM angle |
| Zoko | $49.99–114.99/mo | — | Shopify-native commerce |
| SleekFlow | free; $199–349/mo | — | omnichannel, SEA/MENA |
| Respond.io | $79–279/mo | none | mid-market omnichannel |
| Gallabox | $12–197/mo | — | India/SEA, Razorpay in-chat |
| 360dialog (BSP) | ~$49/mo flat | none | cheapest pass-through at volume, API-only |
| Twilio (BSP) | usage | +$0.005/msg | great API, markup stings at volume |

**Sticky features** (build order matters): broadcast/campaign manager → template manager → shared team inbox (the daily-habit churn killer) → no-code chatbot/flow builder → CTWA ads integration (72h free window = near-zero cost lead-gen) → drip sequences → catalog/payments in chat.

**Nobody targets Nepal.** duochat markets thinly (claims NPR billing). India players dominate South Asia generally.

## 4. Nepal reality check

- **Viber is king in Nepal**: 10M+ active users; Viber Business Messages via local aggregators (Sparrow SMS, QuickConnect) at ~€0.0022+/msg — **~30× cheaper than WhatsApp marketing to Nepal**. This is why Nepali businesses use Viber+SMS today.
- WhatsApp strong for diaspora/remittance-family + India-linked trade; second-tier domestically but growing.
- Sept 2025 regulatory shock: WhatsApp/FB/IG briefly banned (Meta unregistered), lifted after protests. Residual regulatory risk → argues for **multi-channel architecture (WhatsApp + Viber)** rather than WhatsApp-only.
- **Paying Meta from Nepal is the hard part**: USD billing, NRB prepaid dollar cards capped at $500/yr — can't cover real volume. Routes: (a) BSP invoicing locally, (b) foreign entity + foreign card (**Yoddha Lab's Singapore/USD structure fits exactly**), (c) become the reseller — absorb Meta USD billing centrally, resell to Nepali merchants in NPR. **(c) on top of (b) is the wedge.**

## 5. Strategic take for Sandesh

1. **Positioning:** "WhatsApp marketing without the ban" — official rails, NPR billing, Nepali templates, local support. The blocked-account pain (this product's origin story) is the marketing hook.
2. **Architecture bet:** channel-agnostic message core (WhatsApp Cloud API first, Viber Business Messages second) — hedges both the price gap and the regulatory risk, and no incumbent in Nepal does both well.
3. **Business model:** SaaS subscription (NPR) + prepaid message wallet with margin on Meta/Viber pass-through (mirrors the AI Dialer wallet/margin pattern). Meta fees ≈95% of message cost at Nepal rates, so margin lives in subscription + wallet markup + CTWA/FEP optimization.
4. **Compliance as a feature:** opt-in ledger, STOP handling, quality-rating monitor, frequency-cap awareness, send pacing/warm-up — the product actively keeps merchants green. That IS the differentiation vs "bulk sender" tools that get customers banned.
5. **Watchlist:** Nepal rate card (Sep 1, 2026 publication), MM Lite trajectory, BSUID webhook schema, Embedded Signup v4 (needed for self-serve merchant onboarding at scale — **v2 dies Oct 15, 2026**, see [TECH_PROVIDER.md](TECH_PROVIDER.md)).

## 6. Key uncertainties

0. Whether an inbound **reaction** (`type: "reaction"`) opens/refreshes the CSW — Meta's docs say "messages or calls" without addressing reactions. Current code treats a reaction as window-moving; tracked in issue #43. If Meta disagrees, live sends fail 131047 (handled) but mock mode over-permits.
1. Nepal standalone marketing rate (Oct 1, 2026) — unpublished; current $0.0732 is the planning number.
2. MM Lite becoming mandatory for marketing — BSP speculation, unconfirmed.
3. Per-user cap "~2 marketing/day" — observed, not published.
4. Viber Business Messages exact Nepal rate card — aggregator quotes vary; get a Sparrow SMS quote before committing to dual-channel pricing.
