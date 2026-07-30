---
name: whatsapp-domain
description: >
  WhatsApp Business Platform (Cloud API) domain rules + this repo's code map. Read BEFORE
  touching anything in the send path, webhook path, consent handling, templates, or campaigns.
  Triggers: "send message", "template", "campaign", "webhook", "opt-in", "24 hour window",
  "quality rating", "Cloud API", "Meta API".
---

# WhatsApp domain — rules and code map

## Platform rules (Meta, mid-2026 — verify drift against docs/RESEARCH.md)

1. **Graph API v25.0.** `POST graph.facebook.com/v25.0/{phone_number_id}/messages`.
2. **Business-initiated messages outside the 24h window = approved templates only.**
   Categories MARKETING / UTILITY / AUTHENTICATION; per-delivered-message pricing (marketing
   always charged; utility free inside open window; service conversations free).
3. **24-hour customer-service window** opens on any inbound message → free-form replies allowed.
   Scoped **per (business phone number, customer) pair** — each pairing runs its own timer
   (verified against Meta docs; calls refresh it too). Never gate a send on a contact-level flag.
4. **Quality rating** (GREEN/YELLOW/RED) driven by blocks + spam reports. Messaging limits are
   portfolio-level; tier checks every 6h. Per-user marketing frequency cap exists (error 131049) —
   **UK is exempt (EEA/UK), Australia is not**. Marketing to US +1 numbers is paused platform-wide.
5. **Webhook contract:** GET verify handshake (hub.challenge echo), POST events. Return 200 fast;
   Meta retries aggressively. Statuses can arrive out of order.
6. **AU/UK law on top of Meta policy:** AU Spam Act 2003 + UK PECR — documented consent
   (who/when/how), sender identification, working unsubscribe. `opt_in_source` + `opted_in_at`
   are legal evidence, not decoration.

## Code map (apps/api)

| Concern | Where |
|---|---|
| Transport (real/mock switch) | `app/services/whatsapp/client.rb` (`Client.for(phone_number)` — sends go out on an explicit line), `mock_client.rb` |
| Phone numbers (lines) | `PhoneNumber` model (purpose shared/personal/campaign, default row mirrors workspace columns), `Whatsapp::PhoneNumberSync` (mirror WABA numbers; workspace-column creds only) — invariants in `docs/MULTI_NUMBER.md` |
| Campaign fan-out | `app/services/campaigns/dispatcher.rb` (pins the sending line on the campaign) → `CampaignDispatchJob` → `CampaignSendJob` (idempotent per contact) |
| Consent gate | `Campaign#audience` (opted_in only), `Contact#opt_in!/opt_out!` — consent is contact-level, covers all lines |
| 24h window | `Conversation#window_open?` on `conversations.last_inbound_at` (per line, forward-only `Conversation.touch_window`); enforced in `V1::ConversationsController#reply`. `Contact#window_open?` is display-only |
| Webhooks | `Webhooks::WhatsappController` (ingest, dedupe) → `WebhookProcessJob` (receipts + inbound + STOP); routes by `PhoneNumber.find_by(meta_phone_number_id:)`, ENV self-heal via `adopt_env_line` |
| Inbound routing to members | `Message#routed_owner_id` — personal line assigns to its member, else `Inbox::Router` on private inboxes |
| Status progression | `Message#advance_status!` — forward-only, the ONLY place status changes |
| Counters | `Campaign.update_counters` — atomic, never read-modify-write |
| Mock simulation | `MockLifecycleJob` (delivered→read→reply, same window bookkeeping as live), `MockTemplateReviewJob` |

## Change checklist

- Touching send path? Keep `CampaignSendJob` idempotent (exists? guard) and re-check consent inside the job. Every send carries an explicit `PhoneNumber`; a non-default line must have its own Meta id — never let one ride the default number's credentials.
- Touching windows? The gate is the CONVERSATION's anchor (per line), advanced only via the forward-only conditional UPDATE. Threads inherit the contact anchor only while the workspace is single-number.
- Touching webhooks? Preserve dedupe (`WebhookEvent.ingest!`) and fast-200. New event types: extend `WebhookProcessJob`, add a request spec with a real-shaped payload.
- New template logic? Marketing opt-out validation stays. Template name = lowercase_snake.
- Adding message states? Update DB CHECK constraint + `Message::STATUSES` + `STATUS_ORDER` together.
- Never add an unofficial-API code path. If asked, explain the ban risk and stop.
