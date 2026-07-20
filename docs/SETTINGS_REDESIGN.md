# Settings — research & redesign

**Scope shipped:** reskin + light backend. No billing this pass.
**Date:** 2026-07-17
**Files touched:** `apps/web/src/app/settings/page.tsx`, `apps/web/src/lib/types.ts`,
`apps/api/config/routes.rb`, and three new controllers in `apps/api/app/controllers/v1/`.

---

## 1. Executive summary

The old Settings screen was three stacked cards — **Connection**, a **go-live how-to**, and
**Auto-reply** — all describing one thing: the WhatsApp link. It read like a developer setup panel,
not a place a paying customer manages their account. There was nowhere to change your name, your
password, your business name, or to see who else is on the workspace.

The redesign turns Settings into a **sectioned, navigable account centre** — the shape every SaaS
product uses (Stripe, Linear, Intercom, Twilio) — with a left sub-nav and five focused sections:

> **Account · Workspace · WhatsApp · Automation · Team**

Everything on screen is backed by real data. Three small, safe endpoints were added so the first two
sections actually work. No money code, no faked plan cards, no invented numbers.

---

## 2. Method & skills applied

- **ux-heuristics** — audited the old page against Nielsen's 10 + modern heuristics; findings in §4.
- **uiux-pro-max** — held the Sandesh design-system bar: reuse primitives, semantic tokens only,
  full state coverage (loading / empty / error / success), WCAG AA, one primary action per view.
- **database-administrator / finance-accounting** — consulted for the *deferred* billing work
  (§8) to make the "not yet" call deliberately, not by omission.

Design language is Sandesh's own **"Candy Confident"** system (`globals.css`) — rose-cream canvas,
plum ink, one raspberry pink (`#d61f7a`, AA 4.86:1) for the primary action and live signals, bubble
radii, hairlines over shadows. **Not** the Anthropic coral aesthetic — this product has its own brand.

---

## 3. Current-state audit (before)

| Card | What it did | Editable? |
|---|---|---|
| Connection | Read-only Meta status (phone ID, WABA ID, token, quality, tier) + Test button | No |
| Go live in four steps | Static onboarding prose | No |
| Auto-reply | Enable checkbox, business profile, keyword rules | Yes (the only writable thing) |

**Backend truth at audit time:**
- `Workspace` holds `name`, `mode`, `phone_number_id`, `waba_id`, `quality_rating`,
  `auto_reply_*`, `business_profile`.
- `User` holds `name`, `email`, `password` (`has_secure_password`), `role` (`owner` / `member`).
- `PATCH /v1/settings` could **only** write the auto-reply fields.
- No endpoint to edit your profile, rename the workspace, or list teammates.

So the UI could honestly surface far more than it did — the data existed; the screen just didn't use it.

---

## 4. Heuristic findings on the old screen

Each finding names the violated heuristic and a severity (0 = none, 4 = catastrophic).

1. **Match between system & real world — S3.** "Settings" that can't change your name, email or
   password breaks the mental model of what "settings" means. Users go looking and leave empty-handed.
2. **Visibility of system status / recognition — S2.** No account identity on the page: who am I signed
   in as? What's my role? Which workspace? A SaaS account page answers those first.
3. **User control & freedom — S2.** Auto-reply saved via an inline text string (`"Saved."`) instead of
   the app's existing `Toast` system — inconsistent, easy to miss, no error affordance parity.
4. **Consistency & standards — S2.** Everything lived in one flat scroll. As settings grow (billing,
   notifications, API keys), a flat page collapses. SaaS convention is a sectioned sub-nav.
5. **Aesthetic & minimalist design — S1.** Developer-setup framing (`apps/api/.env`, ngrok) sat at the
   same visual level as customer-facing controls, with no hierarchy separating "operator" from "user".
6. **Flexibility & efficiency — S1.** No way to see or manage the team, the single most-expected
   multi-user SaaS setting after profile and billing.

None were *broken* accessibility (the old page was already reasonably accessible) — the gaps were
**information architecture and completeness**, which is exactly what a "sell it as a SaaS" ask targets.

---

## 5. SaaS benchmark — what a settings surface is expected to have

Observed across Stripe, Linear, Intercom, Twilio, Vercel. ✓ = shipped now, ○ = deferred with a plan.

| Section | Expectation | Status |
|---|---|---|
| Account / profile | Name, email, password, role | ✓ |
| Workspace / org | Business name, identity, created date, member count | ✓ |
| Integration / connection | Provider status + health check | ✓ (WhatsApp) |
| Automation | Product-specific behaviour | ✓ (auto-reply) |
| Team / members | Who has access, roles, invites | ✓ (invites, roles, removal — Phase 2, §11) |
| Danger zone | Delete workspace | ✓ (Phase 2, §11) |
| Notifications | In-app bell (real events) | ✓ (Phase 3, §12) |
| Billing / plan / usage | Plan, metered usage, invoices | ○ (§8) |
| API keys / webhooks | Programmatic access | ○ (needs a consumer first) |

Eight of nine now present and real — a credible, honest v1 of a SaaS account centre. The one still
deferred (billing) is held deliberately (its own money feature, §8); API keys wait for a real
external consumer so nothing on screen is an inert toggle.

---

## 6. The redesign (after)

### Information architecture
A two-column layout: a **sticky left sub-nav** (vertical on desktop, horizontal scroll-pills on
mobile ≤ `lg`) and a **content column** that swaps the active section. Each section owns its own
data-loading, save action, and success/error feedback — so the page scales by adding a nav entry,
never by growing a longer scroll. The active item uses the same pink-filled pill as the global shell
nav, so the pattern is already familiar.

### Sections

- **Account** — identity strip (avatar initials + name + email + role badge), editable name & email
  with a dirty-state-aware save, and a separate **password** form that requires the current password.
  Client validation: name non-empty, new password ≥ 8 chars, confirmation must match; errors render
  inline by the field, input is preserved on error.
- **Workspace** — business name (editable **only** by an owner; members see it disabled with a reason),
  plus a read-only facts list: mode (Live/Mock badge), member count, created date, workspace ID.
- **WhatsApp** — the old Connection card, restyled as a clean key/value list, with the live **Test
  connection** round-trip (updates the quality badge on success), followed by the go-live steps as a
  numbered, de-emphasised secondary card (operator setup separated from user controls).
- **Automation** — auto-reply, upgraded: an accessible **switch** (`role="switch"`) replaces the raw
  checkbox, `Toast` replaces the inline save string, and an empty-state hint appears when there are no
  keyword rules yet.
- **Team** — real member list (avatar, name, "You" tag, role badge, joined date) with loading skeleton,
  error-retry, and empty states. Invite is a clearly **disabled** button with a `title` reason — honest
  about what's coming without a dead control that looks live.

### Design-system compliance (uiux-pro-max checklist)
- **Primitives reused**, none reinvented: `Card`, `Button`, `Badge`, `Field`, `TextInput`, `TextArea`,
  `EmptyState`, `ErrorRetry`, `Skeleton`, `PageHeader`, `PageSkeleton`, `useToast`. Two small local
  building blocks added (`Avatar`, `Switch`) because no equivalent existed.
- **Semantic tokens only** — `bg-card`, `text-ink*`, `border-line*`, `bg-accent*`, status-soft pairs.
  No raw hex, no `bg-blue-500`.
- **One primary action per section** (`Button variant="primary"`); everything else secondary/ghost.
- **All states covered** per section: default, hover, focus-visible (global ring kept), disabled,
  loading (`Skeleton` + button spinners), empty (`EmptyState` / inline hints), error (`ErrorRetry` +
  inline `role="alert"`), success (`Toast`).
- **A11y** — semantic `<nav>`/`<button>`/`<form>`/`<dl>`; `aria-current` on the active section;
  `role="switch"` + `aria-checked` on the toggle; icon-free (per brand: no emoji-as-icons); labelled
  fields with correct `autoComplete`/`type`; 44px touch targets.
- **Responsive** — verified at the `lg` breakpoint fork: sub-nav collapses to horizontal pills, form
  grids drop to one column, no horizontal overflow.

---

## 7. Backend changes (additive, safe)

| Route | Controller | Purpose | Guardrails |
|---|---|---|---|
| `PATCH /v1/account` | `V1::AccountController` | Edit own name/email; change password | Password change requires correct `current_password` → 422 otherwise; email uniqueness → 422 via existing `RecordInvalid` rescue |
| `GET /v1/workspace` · `PATCH /v1/workspace` | `V1::WorkspacesController` | Read/rename workspace | Rename is **owner-only** → 403 for members |
| `GET /v1/team` | `V1::TeamController` | List workspace members | Scoped to `current_workspace`; marks `is_you` |

All three are workspace-scoped through the existing `current_workspace` tenancy helper — no
`Workspace.first`, no cross-tenant leakage. No migrations, no schema change, no money.

**Verified live** against the dev workspace (`owner@sandesh.dev`): team list returns the member,
workspace rename round-trips, profile name saves, and a wrong current-password correctly returns
`422 {"error":"Current password is incorrect."}`. Test mutations were reverted afterward.

---

## 8. Deliberately deferred (with a plan)

Billing was **explicitly held back** so nothing on screen is faked. When it lands it must be built,
not mocked, under the finance/DBA rules already in this repo:

- **Billing / plan / usage** — integer minor units only, append-only double-entry ledger, idempotency
  keys, usage metered off real message counts, server-side pricing from an effective-dated rate table.
  This is its own feature, not a settings card.
- **Team management** — invitations (tokenised, expiring), role changes, member removal. The read-only
  list shipped now is the honest first slice.
- **Notifications** and **API keys / webhooks** — straightforward once there's demand.
- **Danger zone** — delete/leave workspace, behind confirmation dialogs (`ConfirmDialog` exists).

Adding a nav entry per section is a one-line change to the `SECTIONS` array — the architecture is
ready for each of these.

---

## 9. Verification performed

- `npx tsc --noEmit` — clean, no type errors.
- Rails boots; the three new controllers load.
- All new endpoints exercised end-to-end with a real bearer token (see §7), including the failure path.
- `GET /settings` on the running web dev server → **200** (route compiles and serves under Turbopack).
- Dev data restored to its original values after testing.

---

## 11. Phase 2 — Team management & Danger zone (2026-07-17)

Built on top of the reskin: full team management via **shareable invite links** (no email infra
required — this is a WhatsApp product with no SMTP), plus a guarded workspace-deletion flow.

### Why invite *links*, not invite *emails*
The product has no mail delivery configured. Rather than fake an email send or block on SMTP setup,
invites are **tokenised links the owner copies and shares** however they like (WhatsApp, Slack,
email). This is the same pattern Notion/Linear offer, works with zero infrastructure, and is fully
real end-to-end. When a mail channel exists later, sending the same link by email is additive.

### Data model — `invitations`
New table (migration `20260717200000_create_invitations`), designed to the DBA + repo migration rules:

| Column | Type | Notes |
|---|---|---|
| `workspace_id` | FK → workspaces | scoped, indexed by `t.references` |
| `invited_by_id` | FK → users, `ON DELETE nullify` | who sent it |
| `email` | string, `CHECK lower(email)=email` | invitee |
| `role` | string, `CHECK IN (owner, member)` | enum = string + CHECK + model const |
| `status` | string, `CHECK IN (pending, accepted, revoked)`, default `pending` | |
| `token` | string, **unique index** | the link secret (`SecureRandom.urlsafe_base64`) |
| `expires_at` | timestamptz, NOT NULL | 7-day TTL |
| `accepted_at` | timestamptz | set on accept |

**Partial unique index** `(workspace_id, email) WHERE status='pending'` — the DB guarantee that a
re-invite can't create duplicate pending rows (the app check in the controller is the courtesy).

### Endpoints
| Route | Auth | Purpose | Guardrails |
|---|---|---|---|
| `GET /v1/invitations` | owner | list pending | 403 for members |
| `POST /v1/invitations` | owner | create invite | 422 if email already a member or already invited |
| `DELETE /v1/invitations/:id` | owner | revoke (→ `revoked`) | scoped to workspace |
| `GET /v1/invite/:token` | **public** | preview for accept page | returns `{valid:false, reason}` if expired/used/bad |
| `POST /v1/invite/:token/accept` | **public** | create the user + return a session | atomic (`Invitation#accept!`); 422 if email already registered |
| `PATCH /v1/team/:id` | owner | change a member's role | **can't demote the last owner** → 422 |
| `DELETE /v1/team/:id` | owner | remove a member | **can't remove yourself or the last owner**; FK-safe (rescues note authorship) → 422 |
| `DELETE /v1/workspace` | owner | delete workspace + all data | requires `confirm` == workspace name → 422 otherwise |

Every guard was exercised live (create → preview → accept → promote → self-removal 422 → remove 204 →
clean). The two "last owner" invariants keep a workspace from ever being orphaned.

### Frontend
- **Team** section: owner sees a working **Invite member** modal (email + role), a **Pending
  invitations** card (copy-link + revoke, expiry shown), and per-member **role dropdown** +
  **Remove** (behind `ConfirmDialog`). Members see a read-only roster. Full loading/empty/error states.
- **Danger zone** section (new nav entry, danger-tinted, divider-separated): owner-only
  **Delete workspace** with a **type-the-name-to-confirm** modal; on success clears the session and
  routes to `/login`. Non-owners get an honest explanation instead of a dead control.
- **Public accept page** `apps/web/src/app/join/[token]/page.tsx` — previews the invite (workspace,
  inviter, role, email), collects name + password, accepts, stores the session, lands on the
  dashboard. `/join/*` is whitelisted as public in the shell. Invalid/expired links render a clear
  message with a sign-in link. Matches the signup page's visual language.

### Deliberately still deferred
- **Leaving a workspace** as a member (a `POST /v1/team/leave`) — small, additive; not needed for the
  demo since an owner can remove members.
- **Notifications** and **API keys/webhooks** — still held until there's a real channel/consumer.
- **Billing** — unchanged from §8; its own money feature.

---

## 12. Phase 3 — Leave workspace & in-app notifications (2026-07-17)

### Leave workspace
`POST /v1/team/leave` — the signed-in user removes their own access. Guard: an owner can't leave while
they're the **last owner** (422 with a "make someone else an owner first" message); FK-safe like member
removal. UI: a **Leave workspace** card in the Danger zone for *everyone* (members previously only saw a
note), behind a `ConfirmDialog`; on success clears the session and routes to `/login`.

### In-app notifications (the honest version of "notifications")
No email/SMTP — this is the **in-app bell** only, fired by **real events**, so there are no inert toggles.

**Data** — `notifications` table (migration `20260717220000`): per-`user` + `workspace`, `kind`
(`CHECK IN` campaign_completed / member_joined / inbound_message / system), `title`, `body`, `link`,
`read_at`, indexed `(user_id, created_at)` and `(user_id, read_at)`.

**Triggers (real, not simulated):**
- **Campaign finished** — a `Campaign` `after_update_commit` (fires from *both* completion sites:
  `CampaignSendJob` and `Campaigns::Dispatcher`, since both use `update!`) fans a notification out to
  every workspace member via `Notification.broadcast`.
- **Teammate joined** — `Invitation#accept!` notifies the inviter inside the same transaction.

**Endpoints:** `GET /v1/notifications` (recent 30 + `unread_count`), `PATCH /v1/notifications/:id/read`,
`POST /v1/notifications/read_all`.

**Frontend** — `apps/web/src/components/notification-bell.tsx`: a bell in the shell (desktop sidebar +
mobile header) with an unread badge, polling every 45s, opening a dropdown panel with per-item
read/unread styling, kind-coloured dots, relative timestamps, click-to-navigate (marks read), and
**Mark all read**. Loading, empty ("You're all caught up") and quiet-failure states all covered; the
bell never breaks the shell if the fetch fails.

**Verified:** completing a campaign created a real `campaign_completed` notification (index shows it,
`unread_count:1`); read/read_all return correctly; leave-as-sole-owner is blocked (422). tsc clean,
82 rspec examples green.

### Still deferred
- **Billing** — unchanged (§8), its own money feature.
- **API keys / webhooks** — waiting on a real external consumer.
- **Notification preferences** (which kinds to receive) — additive once there are more kinds.

---

## 10. How to run

```bash
cd apps/api && bin/dev      # :3451 — migrates, then puma
cd apps/web && npm run dev  # :3450 — ONE dev server only (Turbopack cache)
# open http://localhost:3450/settings  (dev login: owner@sandesh.dev / password1234)
```
