# Tech Provider — onboarding other businesses onto Sandesh

How Sandesh onboards *customers'* WhatsApp accounts, as opposed to connecting a
single business's own number ([GO_LIVE.md](GO_LIVE.md)). This is the multi-tenant
path: Sandesh owns one Meta app; every customer owns their own Business
Portfolio → WABA → phone numbers. That split is the only shape Meta supports for
a Tech Provider, and it is what makes the customer — not Sandesh — the party
Meta bills.

**Facts below verified against Meta's live docs on 2026-07-31.** Meta reshuffles
this material often, and it moved the whole WhatsApp docs tree from
`/docs/whatsapp/…` to `/documentation/business-messaging/whatsapp/…` at some
point before that date. Re-check before acting on anything here.

## Where we are

| Phase | State |
|---|---|
| 0 · ENV credentials bound to one workspace | **done** — `WHATSAPP_ENV_WORKSPACE_ID`, see [GO_LIVE.md](GO_LIVE.md) |
| 1 · Business Verification + App Review | **blocked on the open decisions below** — no code left to write |
| 2 · Connection lifecycle (alongside `workspaces.mode`, which stays derived) | **done** — `workspaces.connection_status`, `Workspace#connection_state` |
| 3 · Embedded Signup v4 + token exchange + WABA-keyed webhook routing | **done** — [`Meta::EmbeddedSignup`](../apps/api/app/services/meta/embedded_signup.rb) |
| 4 · `wabas` table, `Workspace 1:N WABA` | deferred until a second WABA is real |

App lifecycle callbacks (deauthorize, data deletion) are **built** — endpoints
below.

## The onboarding flow, as built

Signup → `/onboarding` gate → **Connect WhatsApp** → Meta Embedded Signup →
one-time code → server-side exchange → connected dashboard.

| Step | Where |
|---|---|
| Browser: FB Login for Business, `response_type: code`, `WA_EMBEDDED_SIGNUP` postMessage | [`meta-signup.ts`](../apps/web/src/lib/meta-signup.ts) |
| `POST /v1/connection/embedded_signup` (owner-only) | [`V1::ConnectionController`](../apps/api/app/controllers/v1/connection_controller.rb) |
| Code → BISU | [`Meta::TokenExchange`](../apps/api/app/services/meta/token_exchange.rb) |
| **Verify the grant**, read the WABA, `POST /{waba}/subscribed_apps`, persist | [`Meta::EmbeddedSignup`](../apps/api/app/services/meta/embedded_signup.rb) |
| Initial sync: numbers → `/register` → templates → business profile | [`ConnectionSyncJob`](../apps/api/app/jobs/connection_sync_job.rb) |
| Connection loss: `account_update` webhook, Cloud API error 190, failed verify | [`WebhookProcessJob`](../apps/api/app/jobs/webhook_process_job.rb), [`Whatsapp::Client`](../apps/api/app/services/whatsapp/client.rb) |

Three things in there are load-bearing and easy to lose in a refactor:

1. **`verify_grant` is the security gate.** The `waba_id` and `phone_number_id`
   arrive from the customer's browser and are attacker-controlled. `debug_token`
   is what proves the issued token actually manages the claimed WABA. Without
   it, any signed-in user could POST a stranger's WABA id and read their
   templates and numbers. Absent granular scopes fail closed.
2. **`subscribed_apps` is not optional.** Skip it and Meta delivers no webhooks
   for the customer's WABA at all — the connection looks perfect and the inbox
   stays permanently empty.
3. **`POST /{phone_number_id}/register` is what makes a number able to send.** A
   line can be synced, displayed, and quality-rated while still being unable to
   deliver a single message.

### Before App Review: the simulated path

[`Meta::MockEmbeddedSignup`](../apps/api/app/services/meta/mock_embedded_signup.rb)
fabricates a WABA and runs the same persist + sync code path. It is offered
**only** when `META_APP_ID`/`META_APP_SECRET` are unset — a server that can
connect for real never hands anyone a fabricated "connected" badge. It pins
`force_mock`, and Settings refuses to unpin it, because leaving demo mode on a
fabricated token would make `live?` true and point every send at the real Graph
API with credentials Meta has never seen.

This exists precisely because of the ordering problem below: App Review wants a
screen recording of a working integration, so the integration has to be
buildable and demonstrable first.

### Environment

`apps/api/.env` — `META_APP_ID`, and `META_APP_SECRET` (defaults to
`WHATSAPP_APP_SECRET`; one Meta app, one secret).
`apps/web/.env` — `NEXT_PUBLIC_META_APP_ID`, `NEXT_PUBLIC_META_CONFIG_ID` (the
Facebook Login for Business configuration id), optional
`NEXT_PUBLIC_META_GRAPH_VERSION`. Leave all of them unset for the simulated path.

## The two requirements

Meta's Tech Provider getting-started page lists exactly two, in this order:

**1. Business Verification.** Verify the legal entity with Meta: business name,
address, phone, email, website, proof you're connected to it, and registry
documents if asked. Needed because an app requesting Advanced Access must be
connected to a verified business. Pure paperwork — start it first, it gates
everything and has no code dependency.

**2. App Review** for Advanced Access to the permissions below. Requires app
icon, privacy policy URL, app category, a written use-case description **per
permission**, and a **screen recording per permission** — Meta states explicitly
that a screenshot is not accepted. Stated turnaround is roughly 24 hours.

> **This ordering matters more than it looks.** App Review needs a video of the
> integration actually using each permission — a customer completing Embedded
> Signup, a template being created, a message being sent and received. So App
> Review cannot be submitted until Phase 3 exists and runs against a test WABA.
> Business Verification is the item that starts today; App Review is the item
> that waits on code. An earlier plan in this repo had App Review as the long
> pole — it is not, Business Verification is.

## Permissions

| Permission | Why | Needed |
|---|---|---|
| `whatsapp_business_management` | reach clients' WABAs — templates, numbers, profile | yes |
| `whatsapp_business_messaging` | send and receive on clients' behalf | yes |
| `whatsapp_business_manage_events` | log events for ads targeting, Marketing Messages API | only if MM Lite / CTWA ads land |

All need **Advanced Access**, which is the thing App Review grants. Without it,
`whatsapp_business_management` calls against a WABA you don't own return error
code `200`.

## Tokens

Embedded Signup returns the customer's **WABA ID**, **business phone number
ID**, and an **exchangeable code**. The backend exchanges that code
server-to-server for a **business integration system user access token** (BISU).

BISU is not the same thing as a plain system user token, and the distinction
matters for the schema:

- **System user token** — represents *your* business, for your own assets.
- **Business integration system user token** — scoped to one onboarded
  customer. This is what a Tech Provider stores per connection, and what lets
  Sandesh act without re-prompting the customer.

Meta's docs describe these as long-lived and do **not** publish an expiry. They
say nothing about revocation mechanics either, so the revocation-handling job
(one of the four gaps in the original architecture note) still has to be
designed from webhook signals rather than from a documented TTL.

Practical consequence: name the column `business_token` or
`business_integration_token`, not `system_user_token` — the original proposal
used the wrong token type's name.

**As built**, the BISU lands in the existing `workspaces.access_token` column
(encrypted) rather than a new one, so `Whatsapp::Credentials` resolution and
every send path stay untouched; `workspaces.token_source` records that it came
from Embedded Signup rather than a paste. Since Meta publishes no expiry, the
revocation-handling job is replaced by three live signals — Cloud API error 190
on send, a failed `POST /v1/connection/verify`, and the `account_update`
webhook. Any of them flips `connection_status` to `connection_lost` and notifies
the owner; **credentials stay on the row**, so reconnecting never costs the
customer their contacts, conversations or templates.

### Customer-initiated disconnect

The deliberate counterpart to a loss. `DELETE /v1/connection` (owner-only) runs
[`Connections::Disconnect`](../apps/api/app/services/connections/disconnect.rb):
`DELETE /{waba-id}/subscribed_apps` so Meta stops delivering webhooks for an
account we no longer serve, then the token is cleared and
`connection_status` becomes `disconnected`.

- **Data is kept.** Contacts, threads, templates, messages and lines all stay.
  Disconnecting is "stop sending on my behalf", not "delete my account" — that
  is a separate request with its own flow. The WABA and phone ids stay too, so
  reconnecting lands on the same rows rather than creating a second WABA.
- **Meta's answer is reported, not enforced.** The usual reason to press
  Disconnect is a connection that is already broken, so the local disconnect
  always happens even if the unsubscribe fails; the response carries
  `meta_unsubscribed`.
- `disconnected` is **not** `connection_lost`. One is a decision and needs no
  alarm, the other is a failure that does. Nothing lifts `disconnected` except
  connecting again — the health probe and `Workspace#connection_restored!` only
  ever clear `connection_lost`, so a stale probe cannot undo the customer's
  choice.

### Proactive detection

All three signals above are *reactive*: each needs the customer to already be
doing something, and two of them mean messages are failing right now. Since
there is no published expiry to schedule against, the probe itself is the
signal — [`ConnectionHealthJob`](../apps/api/app/jobs/connection_health_job.rb)
runs daily and asks Meta two questions per WABA through
[`Whatsapp::ConnectionHealth`](../apps/api/app/services/whatsapp/connection_health.rb):

| Call | Answers | Why both |
|---|---|---|
| `GET /debug_token` (app token) | is the token itself still valid? | Authenticated as the *app*, so it answers even when the customer's token is dead |
| `GET /{waba-id}?fields=id` (customer token) | does the token still reach this account? | A token survives the customer removing Sandesh from their business; its reach doesn't, and `debug_token` would still say `is_valid` |

The bar for flagging a loss is **positive evidence** — `is_valid: false`, or
error code 190 / 200 / 10 — never absence of success. A timeout, a 500 or a rate
limit records `unknown` and leaves the status alone: flipping a working
connection to "connection lost" because Meta blipped would stop that workspace's
campaigns and send the customer back through onboarding for nothing.

The probe is symmetric. A round trip that works clears a `connection_lost` the
customer already fixed, so the banner can't outlive the problem. Notification
fires once per *transition*, not once per probe.

Per WABA, not per workspace: a second WABA is its own account with its own
token, so its failure moves its own row and leaves the primary connection
alone. The primary WABA and the legacy `workspaces` columns describe the same
connection, so `Workspace#connection_lost!` owns both (it dual-writes).

### The deauthorize callback and who it names (G11)

The deauthorize and data-deletion callbacks carry a Facebook *user* id in their
`signed_request`; Embedded Signup gives us `debug_token`'s `user_id`, stored as
`meta_system_user_id`. **These are different id spaces.** The callback names a
*person* who removed the app (an app-scoped id for that human), while a business
integration system user token's `user_id` identifies the *system user* Meta
created for the connection — an entity, not a human. Nothing in Meta's docs
promises the two ever coincide, and there is no documented endpoint that maps
one to the other.

So the linkage is attempted, never assumed. `MetaUserRequest.workspace_for`
matches the callback's id against `workspaces.meta_system_user_id` and
`wabas.meta_system_user_id`, and acts **only on exactly one hit** — two
candidates is "we don't know whose this is", the same fail-closed rule webhook
routing follows. On a match,
[`Meta::UserRequestResolver`](../apps/api/app/services/meta/user_request_resolver.rb)
attaches the workspace and, for a deauthorization, flips `connection_status` to
`connection_lost` and notifies the owner: an app that was removed is a dead
token by definition. Requests that arrived before the customer connected are
re-tried whenever an Embedded Signup run records a new id (`.drain`) — but a
callback older than the connection's own `token_verified_at` links without
acting, since it describes a token that no longer exists.

When nothing matches, the row stays unlinked and the receipt still stands. That
backlog is visible and answerable at `GET /admin/meta_requests`, where an
operator attaches the workspace by hand (the raw Meta payload is all there is to
identify them by) and closes the request. **A deletion request nobody can answer
is an App Review problem**, so unresolvable has to be a state someone reaches
deliberately rather than a queue nobody can see.

The three reactive signals and the daily probe remain the detection mechanism
for connection loss. This callback is a fourth signal when it happens to
resolve, never the one the design depends on.

## Limits and deadlines

- **Onboarding cap: 10 new customers per rolling 7-day window** by default,
  raised through demonstrated API usage. ⚠️ [RESEARCH.md](RESEARCH.md) states
  200 per rolling 7 days — that figure did not reconfirm on 2026-07-31 and
  should be treated as stale until someone re-checks it.
- **Embedded Signup v2 is deprecated 2026-10-15.** Build v4 directly; never
  implement v2. Roughly 11 weeks of runway from 2026-07-31.
- Embedded Signup v4 must be configured with **Facebook Login for Businesses**.
- **Customers add their own payment method** to their WhatsApp Business account
  before messaging works. Under this model Meta bills the customer directly, so
  Sandesh's usage page shows *their* Meta spend, not a Sandesh invoice line.
- Meta's docs list **Access Verification** nowhere in the current Tech Provider
  flow, though [RESEARCH.md:27](RESEARCH.md) records it as a third step. Either
  it was folded into App Review or it applies to a different partner track —
  unresolved, worth confirming before planning around it.

## Sandesh endpoints Meta must reach

Set on the API's public host. Local dev needs a tunnel
(`cloudflared tunnel --url http://localhost:3451`).

| Purpose | URL | Meta dashboard field |
|---|---|---|
| Webhook (events + handshake) | `https://<host>/webhooks/whatsapp` | WhatsApp → Configuration → Webhook |
| Deauthorize | `https://<host>/meta/deauthorize` | Settings → Basic |
| Data Deletion Request | `https://<host>/meta/data-deletion` | Settings → Basic |
| Deletion status (public, user-facing) | `https://<host>/meta/data-deletion/<confirmation_code>` | returned in the callback response |

All three POST endpoints authenticate on `WHATSAPP_APP_SECRET`. The webhook
verifies `X-Hub-Signature-256` ([`Whatsapp::Signature`](../apps/api/app/services/whatsapp/signature.rb));
the two lifecycle callbacks verify a `signed_request` envelope
([`Meta::SignedRequest`](../apps/api/app/services/meta/signed_request.rb)) and
**fail closed in every environment**, including development — only Meta ever
calls them, so an unverifiable request is by definition not from Meta.

Data deletion returns Meta's required shape, `{url, confirmation_code}`, and
records a `MetaUserRequest`. Nothing is purged yet: no Meta user id is stored
against any record until Phase 3, so callbacks accumulate as `received` receipts
and `MetaUserRequest.pending` is the backlog that drains once the linkage exists.
Recording is deliberately unconditional — an unresolvable deletion request is
still a record that must be producible.

## Reference URLs

**Dashboards**

| What | URL |
|---|---|
| App dashboard | https://developers.facebook.com/apps |
| Business portfolio / Business Manager | https://business.facebook.com |
| Meta Business Partners (Tech Partner upgrade) | https://www.facebook.com/business/marketing-partners/become-a-partner |

**Docs** — current tree, verified 2026-07-31

| Topic | URL |
|---|---|
| Partners overview | https://developers.facebook.com/docs/whatsapp/solution-providers |
| Get started for Tech Providers | https://developers.facebook.com/documentation/business-messaging/whatsapp/solution-providers/get-started-for-tech-providers |
| App Review for partners | https://developers.facebook.com/documentation/business-messaging/whatsapp/solution-providers/app-review |
| Partner-led business verification | https://developers.facebook.com/documentation/business-messaging/whatsapp/solution-providers/partner-led-business-verification |
| Business verification (platform-wide) | https://developers.facebook.com/docs/development/release/business-verification |
| Permissions | https://developers.facebook.com/documentation/business-messaging/whatsapp/permissions |
| Access tokens (incl. BISU) | https://developers.facebook.com/documentation/business-messaging/whatsapp/access-tokens |
| Embedded Signup overview | https://developers.facebook.com/documentation/business-messaging/whatsapp/embedded-signup/overview |
| Onboarding business app users | https://developers.facebook.com/documentation/business-messaging/whatsapp/embedded-signup/onboarding-business-app-users |
| Hosted Embedded Signup | https://developers.facebook.com/documentation/business-messaging/whatsapp/embedded-signup/hosted-es |
| Partner-initiated WABA creation | https://developers.facebook.com/documentation/business-messaging/whatsapp/solution-providers/partner-initiated-waba-creation |
| Pricing | https://developers.facebook.com/documentation/business-messaging/whatsapp/pricing |
| Data Deletion Request callback | https://developers.facebook.com/docs/development/create-an-app/app-dashboard/data-deletion-callback |

Dead as of 2026-07-31, do not use: `/docs/whatsapp/solution-providers/become-a-tech-provider`,
`/docs/resp-plat-initiatives/individual-processes/access-verification`.

## Open decisions

These block submission, and none of them are code:

1. **Which legal entity verifies.** Determines billing currency, which registry
   Meta checks, and which market Sandesh can credibly serve. [RESEARCH.md:84](RESEARCH.md)
   frames the Nepal-vs-foreign-entity problem; [CLAUDE.md](../CLAUDE.md) targets
   AU/UK. Those imply different verified entities. Re-verifying under a
   different entity later means starting over.
2. **Which market ships first.** Different rate cards, different consent law
   (AU Spam Act 2003 / UK PECR vs Nepal), different verification story.
3. **Public domain + website.** Business Verification needs a website matching
   the entity; App Review needs a reachable privacy policy and app category.
   Neither exists yet. Blocks both requirements, and it's content work that can
   start immediately.
