# Multi-number per workspace — architecture

*Shipped 2026-07-30. Decision record: [discussion #41](https://github.com/sandesh-io/sandesh-app/discussions/41). Data model: PR #42. Product surface: PR #45.*

## The one fact everything hangs on

Meta scopes the **24-hour customer-service window per (business phone number, customer) pair** — not per WABA, not per workspace (verified against Meta's docs; see [RESEARCH.md](RESEARCH.md) §"Rules of the road"). Quality rating is also per number. A conversation, as Meta sees it, is a *(number, customer)* pairing.

## Design A vs Design B

**Design A — each number is its own front door (what we built).** The customer messages a member's/team's number directly (business card, click-to-chat, website). The webhook hits that line, the window opens on that line, replies flow free-form on the same line. Native alignment with the API.

**Design B — global gateway number relaying to member lines (rejected, do not resurrect).** Customer messages MAIN; member replies from their own number. The inbound opened the window on MAIN only → member's line is template-only, and the template lands as a new chat from an unknown number. Fights the platform on every message.

A main number can still exist under Design A — as a **front desk**: it takes cold inbound and hands off via a `wa.me/<member-number>` link. The customer's click opens a fresh chat, which legitimately opens the window on the member's line. Never relay.

## Data model

- `phone_numbers` — one row per registered line. Every workspace holds a **default row** mirroring the legacy `workspaces.phone_number_id` / `business_phone_number` columns (still the credential source of truth; synced by `Workspace#sync_default_phone_number`, self-healing on read).
- `conversations` and `messages` carry `phone_number_id NOT NULL`; threads are unique per `(phone_number_id, contact_id)` — Meta's real conversation unit. One contact can hold independent threads on different lines.
- The 24h window lives on `conversations.last_inbound_at` — advanced **forward-only from Meta's inbound timestamp** (`Conversation.touch_window`), mirroring the contact-level anchor (`contacts.last_inbound_at`, display-only). Enforced in `V1::ConversationsController#reply` via `Conversation#window_open?`.
- **Consent stays on `Contact`.** Consent runs to the business, not the line (AU Spam Act / UK PECR frame consent per legal sender; Meta's opt-in policy is per business). An opt-out received on any line suppresses campaigns from all lines.

## Line purposes (`phone_numbers.purpose`)

| Purpose | Routing | Notes |
|---|---|---|
| `shared` | `Inbox::Router` / manual claim | The team line. Default for every new row. |
| `personal` | Every inbound thread auto-assigns to the line's `assigned_user` | The member's front door (brokers/agents/consultants). Purpose-checked in `Message#routed_owner_id`, so demoting the line hands routing back to the router; deleting the member demotes their lines to shared first. Assignee required (app-level invariant). |
| `campaign` | n/a (sending only) | Dedicated marketing sender — a bad blast collects blocks on a line no live conversation depends on. One per workspace (partial unique index). The sending line is **pinned on the campaign at dispatch** so mid-blast re-tagging can't split a campaign across sender numbers. Caveat: severe/repeated violations can still trigger WABA-level enforcement. |

## Invariants (violating any is a regression)

1. Non-default lines must carry their own `meta_phone_number_id`; per-line credentials (`Whatsapp::Credentials.for(workspace, phone_number:)`) never fall back to the default number — otherwise sends silently leave on the wrong line while being attributed to the right one.
2. `Whatsapp::Client.for(phone_number)` — every send goes out on an explicit line. Callers never branch on mode.
3. Webhooks route by `PhoneNumber.find_by(meta_phone_number_id:)`, globally (tenant lookup). Missing metadata id → recorded unroutable, never guessed.
4. **ENV go-live self-heal:** an ENV-configured workspace's default row mirrors the *resolved* credential id, and `WebhookProcessJob#adopt_env_line` adopts the ENV number onto the lone live workspace — so inbound STOPs can never be dropped as unroutable while campaigns keep sending (legal failure, not cosmetic).
5. Re-pointing a row at a different Meta id clears that line's conversation window anchors (`PhoneNumber#clear_line_windows`) — simulated/old-line windows have no counterpart at Meta (free-form into one → 131047). Single-line workspaces also clear contact anchors.
6. A new thread inherits the contact's window anchor **only while the workspace is single-number** — with more lines the contact anchor may carry another line's window.
7. Sync-from-Meta (`Whatsapp::PhoneNumberSync`) runs **per WABA, each on its own token**, and pins every line it creates to the account it was read from (`PhoneNumber#waba`) — the `before_validation` default only ever points at the primary, so an unpinned second-account line would resolve the wrong token on send. Only the primary WABA may fall back to the legacy workspace columns, exactly as in `Whatsapp::Credentials`. Accounts are isolated: one dead token folds into `skipped` and never costs the numbers that did sync, while a WABA with no token is reported rather than silently omitted. It is gated on the workspace's **own credential columns**, never the ENV fallback — in a shared-ENV install every workspace resolves the same WABA, and the first mover would otherwise claim (and receive webhooks for) another tenant's lines. It adopts the workspace's own ENV-era default row instead of duplicating its active number, and never steals a meta id already claimed elsewhere.

## Adding a line after onboarding — request → verify → register

Embedded Signup verifies the **first** number. Every number added afterwards goes
through Meta's own OTP flow, driven by `Whatsapp::NumberVerification`:

1. `POST /v1/phone_numbers/:id/request_code` → `POST /{phone-number-id}/request_code`
   (`code_method: SMS|VOICE`, `language`, default `en_US`). Stamps
   `verification_requested_at` + `verification_code_method`.
2. `POST /v1/phone_numbers/:id/verify_code` → `POST /{phone-number-id}/verify_code`
   (`code`). On success, writes `code_verification_status = VERIFIED` **and
   immediately chains** `Whatsapp::NumberRegistration`.

The chaining is the point. **Verification proves ownership; registration is what
makes the line able to send.** A number can be verified at Meta, mirrored into
`phone_numbers`, carry a display number and a quality rating, and still send
nothing until `POST /{id}/register` returns ok — so the two are never reported
separately, and a registration failure is returned as the verify step's failure.
`code_verification_status` and `registered_at` ship as distinct fields for the
same reason: the UI must be able to say "verified, not yet sendable".

Ordering is enforced locally, not left to Meta: `verify_code` refuses a line with
no `verification_requested_at`, because Meta's error for that case reads like a
wrong code and sends the customer hunting for a text that was never sent.

`133005` (PIN mismatch) stays actionable copy, never a retry — the customer
already turned two-step verification on in WhatsApp Manager and no server-side
retry can clear it.

Mock workspaces walk the identical path with no network (`MOCK_CODE`,
`Whatsapp::MockClient` posture) — including the wrong-code branch, so the failure
path is exercised before a customer finds it.

## Removing a line — deregister, never delete

`DELETE /v1/phone_numbers/:id` means two different things, and the difference is
history:

- A line that was ever **registered**, or ever carried a thread, is
  **deregistered at Meta** (`POST /{phone-number-id}/deregister`) and **retired
  locally** (`phone_numbers.deactivated_at`). The row, its conversations and
  every message on it stay exactly where they are.
- A line that was never registered and never carried a thread is a typo row and
  is deleted outright. Nothing is lost.

**Never delete history to reflect a Meta-side removal.** Conversations are unique
per `(phone_number_id, contact_id)` and `messages.phone_number_id` is NOT NULL —
dropping the line orphans every thread that ran on it, along with the evidence
behind every consent decision recorded there. Both associations are
`dependent: :restrict_with_error` for exactly this reason.

A Meta-side failure does **not** block the local retirement. The customer asked
for the line to stop sending; refusing on Meta's behalf would leave it live in
Sandesh — still eligible for campaigns — while they believe it is gone. It is
retired, and Meta's message is returned alongside the updated row.

Retirement demotes a `campaign` line to `shared`: "which line do campaigns leave
from" has exactly one answer (partial unique index), and a dead line holding that
slot would block the replacement the customer is retiring it to make room for.

`PhoneNumber#sendable?` is the gate, checked in `V1::ConversationsController`
(`reply`, `send_template`), `CampaignSendJob` (mid-blast retirement, same
freeze-in-place shape as a suspended workspace), and `Workspace#campaign_phone_number`
(via `PhoneNumber.active`). The default line can be retired by neither route — it
mirrors the workspace's legacy credential columns.

Retired lines stay in `GET /v1/phone_numbers` and in the inbox line filter. They
still own threads; hiding them would hide the customer's own history.

## Business profile — three similarly named things, one collision

| Thing | Who owns it | Who reads it |
|---|---|---|
| `phone_numbers.meta_business_profile` | **Meta**, per phone number. About text, address, description, email, websites, vertical — what a customer sees when they tap the business name in a chat. | Settings card, `ConnectionSyncJob` |
| `workspaces.meta_business_profile` | The **default line's** copy of the above, mirrored for back-compat while the asset-graph migration runs. | existing settings payload |
| `workspaces.business_profile` | The **owner**, free text. Meta never sees it. | `Ai::Responder` only |

The last one is the collision the code already carried. It is unrelated to the
other two and nothing in `Whatsapp::BusinessProfile` touches it.

`GET/PATCH /v1/phone_numbers/:id/profile` → `Whatsapp::BusinessProfile`, which
hits `/{phone-number-id}/whatsapp_business_profile` on the line's **own** WABA
token (a second account's line is administered on its own token, never the
primary's). Owner-only in both directions — the profile carries the business
address and contact email.

Two rules the implementation exists to hold:

- **Write, then re-read.** Meta accepts the POST and then normalises. Echoing
  back what we sent would show the customer a profile that isn't the one live on
  their number, so what we store and return is always Meta's own answer.
- **Only the keys the caller sent.** Meta treats every field it receives as the
  new value, so passing a nil for something the customer didn't touch blanks it.

Values are not validated locally. Meta owns the limits and the vertical
vocabulary, both of which move, and a stale local copy of either would reject
profiles Meta would have accepted; its message is surfaced instead.
`profile_picture_url` is read-only — setting the picture goes through Meta's
resumable-upload flow and a handle, which is a separate integration.

`ConnectionSyncJob` reads through the same service, per active line, isolated
from each other — so an edit made in Settings re-reads identical on the next
sync rather than meeting a second implementation of the same call.

## Capacity reality (from RESEARCH.md)

2 numbers until business verification, 20 after. Per-member numbers are a post-verification capability for teams ≤20; past that a second WABA is required and the template library fragments — treat >20 as out of scope.

## Open follow-ups

- #43 — verify whether reactions open/refresh the window (code currently assumes yes; mock may over-permit).
- #44 — calls open/refresh the window; call webhooks not ingested.
- #46 — consent-event line evidence (wamid + line on STOP), flagging numbers removed from the WABA, per-line quality in the UI.
