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

Rotating the `AR_ENCRYPTION_*` keys makes every stored token permanently
undecryptable. They are marked "MUST be stable forever" in `deploy.yml` for that
reason, and custody is the next section.

---

## Key custody

Not all secrets here are equally expensive to lose. Only the first row has no
recovery:

| Secret | Losing it costs |
|---|---|
| `AR_ENCRYPTION_PRIMARY_KEY` · `_DETERMINISTIC_KEY` · `_KEY_DERIVATION_SALT` | **Every stored WhatsApp token is unreadable forever.** Each customer re-runs Embedded Signup — the one flow we cannot ask them to repeat |
| `SECRET_KEY_BASE` | Every session dies at once (auth tokens are Rails `signed_id`s). Users log back in; nothing is destroyed |
| `POSTGRES_PASSWORD`, `WHATSAPP_VERIFY_TOKEN` | Rotate on the accessory / in Meta's dashboard and redeploy |

### Neither existing home is a backup

The values live in `apps/api/.env.production` on the operator's laptop, and in
the repo's GitHub Actions secrets. That reads like two copies and is not one:

- **GitHub Actions secrets are write-only.** The deploy can use them; nobody can
  read them back. They cannot answer "what was the key".
- The laptop copy is therefore the *only* readable copy, and it is one disk
  failure from taking every customer's connection with it.

So **two independent readable copies are mandatory**, not either/or:

```bash
cd apps/api
bin/secrets push     # -> AWS SSM Parameter Store, SecureString, /sandesh/production/*
bin/secrets check    # confirms both homes match, by digest, exposing neither
```

Parameter Store covers the live risk (the laptop dies) and uses the AWS account
that already fronts the box over SSM, so nothing new is installed. It does **not**
cover losing access to the AWS account itself — the box and the keys would go
together — which is why a second copy belongs in a password manager, outside AWS.
Store the whole `.env.production` there as one secure note, not key by key: a
partial set is what produces a boot that half-works.

Parameter Store is a **backup, not the source**: the deploy still reads
`.env.production` (manual) or the GitHub Actions secrets (CI), exactly as
[DEPLOY.md](DEPLOY.md) describes. Nothing pulls from AWS at deploy time, so a
`bin/secrets push` that was never run changes nothing about the running app —
and everything about what happens after the laptop dies.

### The boot check

`bin/docker-entrypoint` runs `bin/rails sandesh:encryption:verify` on the web
role after `db:prepare`. It reads every encrypted value in the database and tries
to decrypt it (`Encryption::Audit`, which finds the models by asking them, so a
new model with a token on it is covered without editing a list).

Two different failures, deliberately caught in two different places:

- **A missing key** fails in `config/initializers/active_record_encryption.rb`,
  before anything connects. All three or none — a declared-but-empty variable is
  rejected too, because that is how a half-configured deploy actually arrives.
- **A key that is present but wrong** only shows up in the data, which is what
  the boot check reads. On failure the container exits, kamal-proxy keeps routing
  to the previous one, and that container still holds the working keys. A healthy
  run prints `N encrypted value(s) across M attribute(s) decrypt with the current
  keys.`

`SANDESH_SKIP_ENCRYPTION_CHECK=1` boots anyway. It means *the loss is accepted
and those rows are being abandoned* — every affected customer must reconnect. It
is not a way to get a deploy out.

### Restore drill

Run this on purpose, on a schedule, before it is needed — into a scratch
directory, never over a working `.env.production`:

```bash
cd apps/api
ENV_FILE=/tmp/keys-drill/.env.production bin/secrets pull   # 1. recover
ENV_FILE=/tmp/keys-drill/.env.production bin/secrets check  # 2. does it match?
```

Step 2 compares the restored file against Parameter Store. To compare against
what is **actually deployed**, ask the running container — fingerprints are
truncated SHA-256, safe to read and paste:

```bash
bundle exec kamal app exec --reuse "bin/rails sandesh:encryption:fingerprint"
```

Every fingerprint must match the restored copy. If one differs, the restored
copy is the wrong generation of keys — find the right one before deploying, not
after.

A real recovery, in order:

1. **Keys first, database second.** Restoring Postgres onto a box with the wrong
   keys produces a database whose tokens nothing can read.
2. `bin/secrets pull` into `apps/api/.env.production` (or paste from the password
   manager). Refuses to overwrite an existing file without `--force`.
3. Re-enter the same values in the repo's GitHub Actions secrets, so the CI
   deploy matches the manual one. There is no way to verify this by reading —
   the next deploy's boot check is the verification.
4. Deploy, then read the boot log for the `decrypt with the current keys` line.
5. Confirm a real send, on one line, to one number. A token that decrypts still
   has to be a token Meta accepts.

### Rotation

`SECRET_KEY_BASE` can be rotated whenever it needs to be; the cost is that every
user logs in again. The `AR_ENCRYPTION_*` keys cannot, not by replacement — Rails
decrypts with the key that encrypted the value, so swapping them abandons the
data. Active Record supports a list of previous keys for decryption while new
writes use the current one; that is the only non-destructive path, and it is not
configured here. Anyone rotating these must add it first and re-encrypt, or
accept the loss above in writing.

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
| `SANDESH_SKIP_ENCRYPTION_CHECK` | web | Boots past unreadable tokens. Means the loss is accepted (above) |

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
