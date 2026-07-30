# Shared Team Inbox — Competitive Research & Product Spec

*Sandesh's inbox, designed as the daily-habit / churn-killer surface. Compiled 2026-07-17 from a teardown of Wati, AiSensy, Interakt, Gallabox, Zoko, SleekFlow, Respond.io, Trengo, DoubleTick, charles, Bird, DelightChat, Rasayel + WhatsApp session rules.*

## 1. Why it matters

Automations/broadcasts drive **signup**; the shared inbox drives **retention** — it's the surface a team lives in all day. Build it support-desk-grade (Intercom/Front/Chatwoot quality), not a "WhatsApp viewer." The consensus layout is **3-pane**: conversation list (~25%) | active chat (~50%) | collapsible contact-context panel (~25%).

## 2. Feature matrix — table-stakes vs differentiators

| Area | Table-stakes | Differentiator (premium) |
|---|---|---|
| **Layout** | 3-pane, collapsible tabbed right panel | Commerce/CRM-aware context (orders, deal stage) |
| **List** | Activity sort, unread badge, snippet, filters (Open/Mine/Unassigned/Resolved), search, bulk actions | Saved custom views, folders by team, priority flag |
| **Assignment** | Manual assign, assign-to-me, round-robin, **collision detection** | Load/rule-based routing, agent fallback, live typing presence |
| **Lifecycle** | Open→Pending→Resolved, auto-reopen on reply | **Snooze-until**, SLA timers + escalation, disposition tags |
| **Productivity** | **Canned replies via `/`** (arrow+enter, variables), internal notes, @mentions, labels, template send, receipts | Keyboard shortcuts, voice notes, payment/catalog insert |
| **24h window** | **Live countdown**, block free-form when closed, one-click template fallback, reopen guidance | "Closing soon" warning, per-category cost hint |
| **AI (2026)** | **Reply draft/suggest** in composer, conversation summarize | Rewrite/tone/translate, sentiment+auto-tag, **AI agent in the assignment dropdown that hands off to humans** |
| **Automation** | Bot-active indicator + take-over, away/business-hours | Trigger a flow from a conversation, handoff notes |
| **Analytics** | First-response/resolution time, agent perf, volume | CSAT, SLA compliance, real-time supervisor board |
| **Permissions** | Agent vs Admin, chat visibility, notes vs customer-facing, multi-agent on one number, presence | Granular RBAC |

## 3. What Sandesh shipped (2026-07-17)

**Backend (`apps/api`):**
- **Conversation model** — one per contact, `status` (open/pending/snoozed/resolved), `assigned_user`, `snooze_until`, read-tracking (`agent_read_at` → `unread_count`), `effective_status` (auto-wakes snoozed). Auto-touched from **every message path** via `Message after_create` — inbound sets `last_customer_at` and **reopens** a resolved/snoozed thread; **campaign bulk sends don't spawn a thread** until the customer engages.
- **Endpoints** — list with filters (all/mine/unassigned/open/resolved) + counts + search; assign (me/user/null); status (resolve/reopen/pending/snooze); read; reply (window-gated); send_template (window-closed re-engage); **AI `suggest`** (drafts via `Ai::Responder`, never auto-sends).
- **Canned replies** — CRUD, `/shortcut` + `{{name}}` render.
- **Internal notes** — teammate-only, per conversation, with author.
- 80 RSpec examples green.

**Reactions (2026-07-24):**
- The real Cloud API feature: `POST /messages` with `type: "reaction"`, inbound arrives as `messages[].type == "reaction"` (a removal omits `emoji` entirely). One reaction per side per message — `message_reactions (message_id, actor)` is unique, business = one reactor no matter which agent tapped. Meta only accepts reactions to messages **the customer sent**, target must be < 30 days old (else 131009), and reactions only ever get a `sent` receipt. A reaction gets no bubble and no auto-reply, but it does move the 24h window.
- **Message deletion is deliberately absent.** The Cloud API has **no unsend endpoint and no "customer deleted a message" webhook**, so neither half of WhatsApp's delete-for-everyone can be honoured: we can't recall our own message, and Meta never tells us when the customer deletes theirs. A Sandesh-only tombstone would misrepresent both — build it if and when Meta ships the webhook.

**Composer keys:** Enter sends, Shift/Ctrl/Cmd + Enter breaks the line, Enter picks the top match while the `/` saved-reply popup is open. Enter during IME composition (Devanagari, CJK) is left alone — it's confirming a candidate word, not sending.

**Multi-number (2026-07-30):** conversations are keyed per **(phone number, contact)** — Meta's real conversation unit — so one customer can hold independent threads on different lines, each with its own 24h window (`Conversation#window_open?`; the countdown, reply gate and template fallback are all per-thread now). Inbox surfaces appear only when the workspace has >1 line: a line-filter pill row (narrows list **and** tab counts together), a line chip on rows, and a "via <line>" readout in the composer showing where the reply sends from. Personal lines auto-assign their threads to the owning member (`Message#routed_owner_id`); the private-inbox visibility gate composes with this unchanged. Architecture: [MULTI_NUMBER.md](MULTI_NUMBER.md).

**Frontend (`apps/web`):** full **3-pane inbox** —
- **Left**: search + `SegmentedTabs` filters with counts + conversation list (avatar, unread badge, status chip, assignee, snippet).
- **Center**: header with **live 24h window countdown**, assign-to-me, resolve + status menu (pending/snooze 1h/tomorrow); message thread (AUTO badge for bot replies); composer with **`/` canned-reply popup**, **✦ AI copilot** (drafts into the box), read receipts. Window closed → inline **template picker** with variable fill + preview.
- **Right**: tabbed Details/Notes — contact card (consent, source, message count, first seen, tags) + internal notes list with add.

## 4. Roadmap (premium tier, ROI order)

1. **AI agent in the assignment dropdown** (answers autonomously, hands off to human with context) — the 2026 frontier; `Ai::Responder` already exists.
2. **AI rewrite/tone/translate** in the composer (big for Nepali/multi-lingual).
3. **Collision detection + presence** (who's viewing/typing) — kills double-replies.
4. **SLA timers + escalation** + supervisor real-time board.
5. **Saved custom views**, keyboard shortcuts, bulk list actions.
6. **Commerce/CRM context** panel (orders, deal stage) when a data source exists.

## 5. Packaging

Make the **core inbox premium on every tier** (3-pane, filters, assignment, collision detection, canned replies, notes, 24h-window UX, template send) so it becomes a daily habit. Gate: rule/load routing, SLA + escalation, saved views, AI copilot/agent, sentiment/auto-tag, CSAT + advanced analytics, supervisor board, commerce/CRM panels. Consider **unlimited-agent flat pricing** as a sharp differentiator vs Wati/AiSensy per-seat — monetize on AI + automation, not seats (lower friction = stickier).

Sources: full URL list in the research transcript — Wati, AiSensy, Interakt, Gallabox, SleekFlow, Respond.io, Trengo, DoubleTick, Bird, DelightChat, Rasayel, charles docs + WhatsApp session-window + Meta AI-summary documentation.
