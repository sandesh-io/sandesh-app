# Go Live — connecting Sandesh to the WhatsApp Business Platform

Sandesh has no "live switch". A workspace is **live the moment credentials
resolve** — either from `apps/api/.env` (single business) or from per-workspace
overrides in **Settings → WhatsApp** (multi-tenant). Until then every send is
simulated by the built-in mock, and a workspace can be pinned to that demo
behaviour with the **Demo mode** toggle in Settings.

The `.env` credentials belong to **one** workspace, named by
`WHATSAPP_ENV_WORKSPACE_ID` (§2). Every other workspace resolves its own
Settings columns or stays in mock — a token in `.env` is one business's real
Meta connection, and the next person to sign up must not inherit it.

This runbook takes you from nothing to a real send + reply round-trip using
Meta's **free test number** (up to 5 verified recipient numbers — the intended
proving ground before a real number is connected).

> Connecting **one** business's own number is this document. Onboarding *other
> businesses'* accounts — Business Verification, App Review, Embedded Signup —
> is [TECH_PROVIDER.md](TECH_PROVIDER.md).

> **Since Embedded Signup shipped**, Settings → WhatsApp leads with **Connect
> WhatsApp** and the credential fields below live under **Advanced — paste
> credentials by hand**. Nothing in this runbook changed: hand-pasting is still
> the path for your own app or test number, and the only one that works before
> Meta grants Advanced Access. A fresh signup now lands on `/onboarding` first —
> "Explore in demo mode" skips it and pins the workspace to mock.

## 1. Create the Meta app

1. [developers.facebook.com](https://developers.facebook.com) → **Create App**
   → type **Business**.
2. Add the **WhatsApp** product. This provisions a test WhatsApp Business
   Account (WABA) and a free test phone number.
3. On **WhatsApp → API Setup**, note:
   - **Phone number ID** (numeric ID, *not* the phone number)
   - **WhatsApp Business Account ID** (WABA ID)
   - A **temporary access token** (expires in 24 h — fine for a first test).
     For anything durable, create a **System User** in Business Settings and
     generate a token with `whatsapp_business_messaging` +
     `whatsapp_business_management` permissions.
4. Add your own phone as a **recipient number** and verify it (the test number
   can message up to 5 verified recipients).

### App lifecycle callbacks

Meta app → **Settings → Basic**. Both fields must point at the API's public
host, and both must be live before App Review will pass:

- **Deauthorize Callback URL:** `https://<public-host>/meta/deauthorize`
- **Data Deletion Request URL:** `https://<public-host>/meta/data-deletion`

On the deployed stack the API has its own subdomain and kamal-proxy mounts it
at `/api`, so `<public-host>` there is
`api-sandesh.businessphonesystem.org/api` — e.g.
`https://api-sandesh.businessphonesystem.org/api/meta/deauthorize`.
See [`DEPLOY.md`](DEPLOY.md). A local tunnel points straight at `:3451` and
takes no prefix.

Meta calls these with a `signed_request` HMAC'd by `WHATSAPP_APP_SECRET`, so
the secret must be set or every callback is refused (they fail closed in all
environments — only Meta ever calls them). A deletion request is recorded and
answered with a status URL the user can open:
`/meta/data-deletion/<confirmation_code>`.

## 2. Configure Sandesh

Fill in `apps/api/.env` (copy from `.env.example` if you don't have one):

```
WHATSAPP_ACCESS_TOKEN=<token>
WHATSAPP_PHONE_NUMBER_ID=<phone number id>
WHATSAPP_WABA_ID=<waba id>
WHATSAPP_APP_SECRET=<Meta app → Settings → Basic → App secret>
WHATSAPP_VERIFY_TOKEN=<any string you choose>
WHATSAPP_ENV_WORKSPACE_ID=<id of the workspace these credentials belong to>
```

Restart the API (`cd apps/api && bin/dev`). That's the whole switch: Settings
now shows **Live**, and the sidebar pill flips too. Alternatively paste the
same three credentials into **Settings → WhatsApp** for one workspace only.

`WHATSAPP_ENV_WORKSPACE_ID` is **required in production** for the `.env`
credentials to resolve at all — without it every workspace stays in mock, which
is the safe failure (a campaign 422s rather than sending on someone else's
number). Get the id from `bin/rails runner 'puts Workspace.pluck(:id, :name).inspect'`.
In development it may be left blank; the fallback then applies to any workspace,
which is what makes a fresh clone demo-able.

> **Demo workspaces:** if you want to keep demoing without Meta, toggle
> **Demo mode** on in Settings — it pins the workspace to the simulator even
> when `.env` is filled.

### Email (team invitations)

Separate from WhatsApp, and required before real users can be invited —
invitation links are emailed. Any SMTP provider works (Resend, Postmark,
SendGrid, SES):

```
SMTP_ADDRESS=<smtp host>
SMTP_PORT=587
SMTP_USERNAME=<username / api key id>
SMTP_PASSWORD=<password / api key>
MAIL_FROM=Sandesh <no-reply@yourdomain>
WEB_ORIGIN=https://sandesh.businessphonesystem.org   # the WEB app's origin
```

`WEB_ORIGIN` is the **web** app's origin, never the API subdomain. It does
double duty: invite and mailer links point at it, and `cors.rb` allows exactly
this one origin — set it wrong and the browser blocks every API call.

Delivery goes live once address + username + password all resolve. Until then
development writes each message to `apps/api/tmp/mails/` instead of sending, so
you can read exactly what a teammate would get. `MAIL_FROM` must be a verified
sender at your provider or mail silently lands in spam.

## 3. Verify the connection

Settings → WhatsApp → **Test connection**. Success shows your verified name,
display number and quality rating, and stamps "Verified" on the workspace.
Failures are spelled out (an expired temporary token is the most common — paste
a fresh one).

## 4. Subscribe the webhook

Inbound messages, delivery receipts and template review verdicts all arrive by
webhook. The endpoint is `POST /webhooks/whatsapp` on the API (`:3451`).

1. Expose it publicly. For local dev use a tunnel, e.g.
   `cloudflared tunnel --url http://localhost:3451` or `ngrok http 3451`.
2. Meta app → **WhatsApp → Configuration → Webhook**:
   - Callback URL: `https://<public-host>/webhooks/whatsapp` — on the deployed
     stack that is
     `https://api-sandesh.businessphonesystem.org/api/webhooks/whatsapp`
     (see `DEPLOY.md`)
   - Verify token: exactly your `WHATSAPP_VERIFY_TOKEN`
3. Click **Verify and save** — Meta performs the handshake against the API.
4. Under **Webhook fields**, subscribe to every field the API handles —
   `WebhookProcessJob` has a branch for each and Meta delivers nothing for an
   unticked one, with no error to say so:

   **messages** · **message_template_status_update** ·
   **message_template_quality_update** · **template_category_update** ·
   **account_update** · **account_review_update** ·
   **business_capability_update** · **phone_number_quality_update** ·
   **phone_number_name_update**

   Check what is actually ticked without trusting the dashboard:

   ```bash
   bin/rails "whatsapp:webhooks:fields"
   ```

   It reads the app's own subscription from Meta and names anything missing.
   The one that bites quietly is `message_template_status_update`: without it a
   template you submit stays `pending` in Sandesh forever while Meta shows it
   APPROVED, so no campaign can select it. `TemplateStatusReconcileJob` re-reads
   pending templates from Meta every 15 minutes as a floor under that, but it is
   a fallback — tick the field.

Signatures: with an app secret set, every delivery is verified against
`X-Hub-Signature-256` and forgeries are rejected. In production a secret is
**required** — unsigned webhooks are refused outright.

**The app that signs is the app that is subscribed.** Meta HMACs each delivery
with the app secret of whichever app holds the WABA's `subscribed_apps`
subscription — which need not be the app in `META_APP_ID`. If those diverge,
every delivery 403s: Meta reports nothing, receipts silently stop applying, and
the connection still reads "connected". Verification therefore accepts **any**
configured app secret (`META_APP_SECRET` and `WHATSAPP_APP_SECRET`, deduped), so
a migration between apps can hold both. Check and move the subscription with:

```bash
bin/rails whatsapp:webhooks:status[<waba-id>]      # which app is subscribed
bin/rails whatsapp:webhooks:subscribe[<waba-id>]   # subscribe the app that issued this WABA's token
```

Window reset on connect: pointing the workspace at a different phone number ID
(test number → real number, or first go-live from demo mode) clears every open
24-hour window automatically — windows earned on the old/simulated line have no
counterpart at Meta, and a free-form send into one would fail with error 131047.
Customers re-open their window with their next real message.

ENV-only setups self-heal: if credentials live purely in `.env` (workspace
columns empty), the first inbound webhook adopts the ENV phone number ID onto
the default line of the workspace named by `WHATSAPP_ENV_WORKSPACE_ID`, so
replies — including STOP — route correctly. Running "Verify connection" in
Settings does the same thing sooner; do that as part of go-live. If the
binding is unset in production, nothing is adopted and the inbound is recorded
unroutable rather than attached to a guessed tenant.

## 4b. Multiple numbers (optional)

Settings → Numbers manages additional lines once the WABA has more than one
registered number ("Sync from Meta" mirrors them — requires this workspace's
own token + WABA ID in Settings, not just `.env`). Each line can be **shared**
(team inbox), **personal** (all its conversations auto-assign to one member),
or **campaign** (marketing sends leave from it, keeping conversational lines'
quality ratings out of the blast radius). Capacity: 2 numbers before business
verification, up to 20 after. Architecture + invariants: [MULTI_NUMBER.md](MULTI_NUMBER.md).

## 5. Templates

Business-initiated messages outside the 24-hour window are approved templates
only. Two ways to get one:

- **Create in Sandesh** (Templates → New): submitted straight to Meta for
  review; status flips to *approved* automatically via webhook when the verdict
  arrives (minutes to 24 h; test WABAs usually approve in minutes).
- **Sync from Meta** (Templates → Sync from Meta): imports templates that
  already exist on the WABA, including status and quality. Use this too if a
  campaign ever fails with "template out of sync".

Note: marketing templates need an opt-out line ("Reply STOP to opt out") — both
Meta and AU/UK law expect it, and Sandesh enforces it at creation.

## 5b. Key custody — do this before the first real customer

The moment a customer connects through Embedded Signup, their access token is in
the database encrypted with the `AR_ENCRYPTION_*` keys. Lose those keys and no
recovery exists but asking every customer to run Embedded Signup again.

```bash
cd apps/api
bin/secrets push     # -> AWS SSM Parameter Store, then reads it back to verify
bin/secrets check    # both homes agree, by digest, exposing neither value
```

Then put a copy of `.env.production` in a password manager **outside** AWS, and
run the restore drill once so it is known to work rather than assumed:
[OPERATIONS.md → Key custody](OPERATIONS.md#key-custody). The deploy refuses to
serve on keys that cannot read the data already stored, which turns this from a
silent loss into a failed deploy — but only after the keys are already wrong.

## 6. First live send

1. Make sure your verified recipient exists as an **opted-in contact**
   (Contacts → import or add; consent source is recorded).
2. Create a campaign with the approved template → send.
3. Watch the campaign counters move on real webhooks: sent → delivered → read.
4. Reply from your phone — the message lands in the Inbox and opens the
   24-hour window for free-form replies.
5. Reply `STOP` — the contact is opted out immediately and excluded from
   future campaigns (consent event recorded).

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| Settings still shows Mock after filling `.env` | API not restarted, or Demo mode pinned on, or token+phone-number-id not both set, or (production) `WHATSAPP_ENV_WORKSPACE_ID` unset / pointing at a different workspace |
| Test connection: "token expired/invalid" | Temporary token lapsed — generate a new one (or mint a System User token) |
| Everything worked, then died at a round hour | The token was the 24h temporary one from **WhatsApp → API Setup** (Graph error 190, subcode 463). Mint a System User token and install it: `WHATSAPP_ACCESS_TOKEN=... bin/rails whatsapp:tokens:set[<waba-id>]`. Audit all of them with `bin/rails whatsapp:tokens:check` |
| Webhook verify fails in Meta dashboard | `WHATSAPP_VERIFY_TOKEN` mismatch, or tunnel not reaching `:3451`. Note the handshake uses the verify token only — it can pass while every POST is rejected on signature |
| Inbound replies never appear | Webhook not subscribed to **messages**, or signature rejected. Logs say `Rejected webhook: X-Hub-Signature-256 did not match…` — the subscribed app's secret is not configured here (see §4) |
| Campaign fails "template … out of sync" | Template edited/removed on Meta's side — press **Sync from Meta** |
| Sends fail with per-user marketing limit | Meta caps marketing messages a person receives per day across all businesses — not retryable, try a different recipient |
| Campaign 422 "connection is incomplete" | One of token / phone number ID is missing — finish Settings or enable Demo mode |

Reference: `docs/RESEARCH.md` (platform rules, pricing, quality tiers).
