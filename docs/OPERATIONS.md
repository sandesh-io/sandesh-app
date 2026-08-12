# Operations

Running Sandesh once real customers are on it. Phase 7 of the onboarding
roadmap: the onboarding cap, worker fairness, rate-limit handling, the health
signals, and how tokens stay out of everything.

Deploy mechanics live in [DEPLOY.md](DEPLOY.md). Realtime lives in
[REALTIME.md](REALTIME.md). This is the file for *is it working, and if not,
whose fault is it*.

---

## The first question: which tenant is broken

`GET /admin/dashboard` → **Accounts needing attention**. The card is absent
when nothing is wrong; that absence is the answer, not a missing feature.

Each entry is one WABA — not one workspace. A workspace holding two accounts
can have one healthy and one dead, and a single verdict would hide it.

Three sections, split because they fail independently:

| Section | Failing means |
|---|---|
| `sends` | our side, or the customer's quality rating |
| `webhooks` | Meta's side, or our worker |
| `connection` | the credential, and whether it has been flapping |

`GET /admin/workspaces/:id` carries the same report per WABA for one tenant.

### Reading the numbers honestly

- **`failure_rate` is `null`, not `0`, when nothing was sent.** An idle account
  is not a healthy one; it is an unmeasured one.
- **`measured` is smaller than `received`** whenever Meta sent no usable
  timestamp. Lag percentiles describe `measured` only — an unmeasured event
  must never be counted as a fast one.
- **`unprocessed` that only grows is the clearest sign the worker is wedged.**
  Check the `webhooks` pool first (below), then GoodJob's error column.
- **`losses_in_window` on an account that currently reads `connected`** is the
  whole reason the history exists. A WABA that dropped and recovered three
  times overnight looks perfect at 9am, which is when someone asks why last
  night's campaign failed.

### Webhook lag, specifically

Lag is `processed_at − event_at`: Meta's clock to ours, per event, stamped by
`WebhookProcessJob`. It is the one operational signal that **cannot be
reconstructed later** — once the row is written, nothing else remembers when
Meta said the thing happened.

Two deliberate gaps in the measurement, both of which prevent flattery:

- The anchor is the **newest** Meta timestamp in a batch, so an old redelivery
  riding along doesn't report hours of lag for work that arrived seconds ago.
- A **future** timestamp is dropped rather than clamped. Clock skew reporting
  as zero lag would quietly pull the percentiles down.

Warning threshold is 120s at p95 — the point where the inbox is visibly stale
to the customer and lag stops being a statistic.

---

## Meta's onboarding cap

Meta allows **10 new customers per rolling 7 days** by default for a tech
provider, raised on demonstrated usage. It is enforced at Meta, at the *end* of
Embedded Signup, as an opaque Graph error — after the customer has already
built a Business Portfolio, verified a number and granted permissions.

`Onboarding::Capacity` counts the window ourselves and refuses before the flow
opens, naming the date a slot reopens. The dashboard shows used / remaining /
when the oldest slot expires.

What counts:

- **First connections only.** `wabas.connected_at` survives a reconnect
  (`Waba.stamp_connection` writes `reconnected_at` instead) precisely so this
  stays honest. A customer recovering from a revoked token is not a new
  customer, and their reconnect is never blocked.
- **Real accounts only.** Simulated connections (`mock-` prefix) touch nothing
  at Meta and consume nothing.
- **App-level, not tenant-level.** One Meta app serves every tenant, which is
  why the numbers live in the operator console and not in a customer's
  dashboard.

When Meta raises the cap, set `META_ONBOARDING_LIMIT` — the raise is granted at
Meta long before anyone edits this repo.

---

## Worker fairness

The worker runs **three separate GoodJob pools**, not one shared pool:

```
GOOD_JOB_QUEUES="webhooks:2;campaigns:2;-webhooks,campaigns:1"
```

Without the split, a 10k-contact campaign owns every worker thread and inbound
messages, delivery receipts and STOP handling queue behind it — the inbox
visibly freezes for every tenant while one tenant sends. `webhooks` gets the
most because it is the only queue a customer is waiting on in real time. The
last pool excludes the other two **by name** rather than using `*`, so it
cannot be consumed by the very queues it exists to be independent of.

Thread arithmetic is load-bearing: every execution thread checks out an Active
Record connection, and so do the notifier, poller and cron listener.
`RAILS_MAX_THREADS` on the job container must exceed the total or the capsule
deadlocks waiting on its own pool. `spec/config/good_job_queues_spec.rb` reads
`deploy.yml` and fails if the sum stops fitting — both failures are silent in
CI and obvious only in production.

Within the campaigns pool, `CampaignSendJob` is throttled **per WABA**
(`CAMPAIGN_SENDS_PER_WABA`, default 1), so one account cannot hold both threads
while another tenant's campaign waits. The WABA is the unit because Meta scopes
throughput to the account: a workspace with two WABAs genuinely has two
budgets, and keying on the workspace would throttle it against itself.

**`perform_limit`, never `enqueue_limit`.** `enqueue_limit` discards the surplus
job, and a discarded campaign send is a message the customer paid for and
nobody receives.

---

## Rate limits

Cloud API limits are per WABA. Every code below is transcribed from Meta's live
error reference, **verified 2026-08-12**. Nothing may be added here from
memory — a wrong code is invisible until the exact failure it was meant to
handle arrives.

| Code | Meta's name | Handling |
|---|---|---|
| `4` | Application rate limit | retry |
| `2` | Temporary downtime / overloaded | retry |
| `80007` | WABA rate limit | retry |
| `130429` | Throughput limit | retry |
| `131056` | Recipient throttle (per pair) | retry, **paced in minutes** |
| `131000` | Unknown error ("Try again") | retry |
| `131048` | Send restrictions (spam) | terminal |
| `131064` | Template classification enforcement | terminal |
| `133016` | Registration attempt limit | terminal |

The last three lift on Meta's clock — an enforcement period is days — so
retrying inside a job burns every attempt against a verdict that cannot change
in time.

Two things that are easy to get wrong:

- **A 5xx is Meta failing to answer, not Meta's answer.** An unmapped code
  inside a 502 is transient and retried; the same code inside a 400 is not. A
  documented-terminal code still wins either way — *this number is not on
  WhatsApp* does not become true again because the envelope said 500.
- **Backoff has to spread.** Rails' `:polynomially_longer` jitters by 15% of
  the delay, which is 0.15s on the first retry. For the thousands of jobs a
  campaign fires into one limit within the same second, that is no spread, and
  they hit the limit again together. `Whatsapp::Error.retry_delay` spreads them
  across a full interval and paces per code.

---

## Token hygiene

A WhatsApp access token in a response body is a breach, not a bug: the holder
can send as the customer, read their templates and run up their Meta bill. It
is also silent — nothing fails, the UI looks right, and the token lands in a
browser cache and a proxy log.

The rules, all covered by `spec/requests/token_hygiene_spec.rb`:

- Encrypted at rest on **both** models that store one (`workspaces`, `wabas`).
  Easy to forget on a new model and invisible until someone reads a backup.
- Never serialized. `has_token` is the entire contract: the browser learns
  whether a credential resolves, never what it is.
- Filtered from logs and error reports, so a token never rides an exception
  payload into a third-party service.
- The operator console is cross-tenant, which makes it the worst possible place
  for a leak — one response would carry every customer's credential. It is
  swept by the same spec.

Rotating `SECRET_KEY_BASE` or the `AR_ENCRYPTION_*` keys makes every stored
token permanently undecryptable. They are marked "MUST be stable forever" in
`deploy.yml` for that reason.

---

## Environment variables

| Variable | Where | Effect |
|---|---|---|
| `META_ONBOARDING_LIMIT` | both | Overrides Meta's 10-per-7-days cap once Meta raises it |
| `GOOD_JOB_QUEUES` | worker | Pool split; unset means one shared pool (dev default) |
| `GOOD_JOB_MAX_THREADS` | worker | Fallback for a pool that names no count |
| `CAMPAIGN_SENDS_PER_WABA` | worker | Concurrent campaign sends one account may hold |
| `RAILS_MAX_THREADS` | both | Puma threads (web) / AR pool ceiling (worker) |
| `CABLE_WORKER_POOL` | web | Action Cable threads; the other half of the web AR pool |

---

## Still to do

- **Send counters are computed on read.** No rollup table, deliberately: a
  counter drifts from the truth after the first backfill, and the fleet is
  small enough that these are indexed range scans. When that stops being true,
  the fix is a nightly rollup — not a counter column.
- **No alerting.** The console answers the question when someone asks it;
  nothing asks on their behalf yet.
- **The inbox still polls at 30s** behind the realtime socket. Deleting the
  polls wants the lag numbers above to prove it is safe first
  ([REALTIME.md](REALTIME.md)).
