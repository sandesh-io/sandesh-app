# Sandesh — WhatsApp marketing on the official rails

Marketing SaaS for AU/UK audiences built on the **WhatsApp Business Platform (Meta Cloud API)**.
Never suggest or integrate unofficial WhatsApp APIs (Baileys, whatsapp-web.js, hosted bridges) — ban risk
is existential; the official API is the entire point of this product. Research: `docs/RESEARCH.md`.

## Layout

| Path | What | Port |
|---|---|---|
| `apps/api` | Rails 8.1 API-only · Postgres 16 · GoodJob · RSpec | **:3451** |
| `apps/web` | Next.js 16 · TypeScript · Tailwind v4 | **:3450** |
| `docs/` | Research + product docs | — |

DB: `sandesh_development` / `sandesh_test`.

**Auth + tenancy (Phase-2, live):** Bearer token (Rails `signed_id`, 30-day expiry) via
`POST /v1/auth/login|signup`; every `/v1` endpoint requires it and is scoped to
`current_user.workspace` — never `Workspace.first` in app code. Webhook routing is the only
exception, in exactly two forms: message/status events by
`PhoneNumber.find_by(meta_phone_number_id: metadata.phone_number_id)`, and WABA-level events
(`account_update`, `phone_number_*_update`, which carry no phone number) by
`Waba.find_by(waba_id: entry.id)&.workspace`, falling back to the legacy
`Workspace.find_by(waba_id: entry.id)`. Both fail closed — no match means drop it, never guess.
Dev login: `owner@sandesh.dev` / `password1234`.
FE stores the token in localStorage (`src/lib/api.ts`), 401 → redirect `/login`.

## Run

```bash
cd apps/api && bin/dev        # migrates first, then puma on :3451 (GoodJob runs :async in-process)
cd apps/web && npm run dev    # :3450
cd apps/api && bundle exec rspec
```

- **Pending migrations 500 EVERY request** (incl. anything the web app calls). First move on any mysterious API 500: `bin/rails db:migrate`. `bin/dev` runs `db:prepare` on boot for this reason.
- Only ONE `next dev` per app ever — two corrupt the Turbopack cache (`rm -rf apps/web/.next` to recover).
- Background jobs: GoodJob (Postgres-backed). Dev = `:async` inside puma, no separate worker. Prod = `good_job start` (see `Procfile`). If campaigns stick in `sending`, check job execution first.
- Deploy: API only, Kamal 2 to one arm64 EC2 box (`apps/api/config/deploy.yml`), served at `/api` behind `kamal-proxy` + Cloudflare Tunnel. Web does NOT deploy there — it ships to an edge host (Cloudflare) separately. CD: merge to `develop` deploys via self-hosted runner. Runbook: `docs/DEPLOY.md`.

## Domain rules (never violate)

1. **Consent is the product.** Only `opt_in_status = 'opted_in'` contacts receive campaigns (`Campaign#audience`). Every opt-in records `opted_in_at` + `opt_in_source` — legal evidence under AU Spam Act 2003 / UK PECR. `STOP` inbound opts out immediately.
2. **Templates:** business-initiated messages outside the 24h window are approved templates only. Marketing templates must contain an opt-out line (model validation enforces).
3. **24-hour window is per (phone number, contact) — Meta's actual scoping.** Free-form messages only while `conversation.window_open?` (this thread's `last_inbound_at` < 24h, Meta-timestamp anchored, forward-only via `Conversation.touch_window`). API returns 422 otherwise — don't bypass. `Contact#window_open?` is display-only ("any line open"), never a send gate.
4. **Webhooks are idempotent:** raw payload → `WebhookEvent.ingest!` (SHA-256 dedupe) → 200 fast → `WebhookProcessJob`. Never process inline; Meta retries non-200s aggressively.
5. **Receipts arrive out of order:** only `Message#advance_status!` may change message status (forward-only). Campaign counters move via `Campaign.update_counters` (atomic), never `counts[:x] += 1`.
6. **Mock vs live:** `Whatsapp::Client.for(phone_number)` picks transport; callers never branch on mode. Mock mode must stay a faithful simulation of the same code paths. `Workspace#live?` is **derived** — credentials resolve (`Whatsapp::Credentials`: workspace column → ENV) and `force_mock` is off; the `mode` column is synced back-compat only, never branch on it. Go-live runbook: `docs/GO_LIVE.md`.
7. **Every conversation and message lives on exactly one line** (`phone_number_id`, thread unique per `(phone_number_id, contact_id)`). Sends go out on an explicit `PhoneNumber`; non-default lines need their own Meta id and never fall back to the default number's credentials. Consent stays contact-level (runs to the business, not the line). Full invariants: `docs/MULTI_NUMBER.md`.
8. **Meta's asset chain is rows, not columns** (`Workspace → MetaBusiness → Waba → PhoneNumber`). The
access token is scoped to the WABA, so credentials resolve `phone_number.waba` → workspace
`primary_waba` → legacy `workspaces` columns → ENV — and only the PRIMARY WABA may use that
fallback. A second WABA's line sends on its own token or on nothing. `workspaces` credential
columns are still dual-written and authoritative (step 3 of `docs/ASSET_GRAPH.md` is not done).

## Database discipline

- Enums = string columns + CHECK constraints (see `db/migrate/*_create_core_schema.rb`). New states: update CHECK + model const together.
- Invariants live in the DB: NOT NULL, FKs, unique indexes (e.g. `wa_message_id`, `(workspace_id, wa_id)`). App validations mirror, never replace.
- New migrations: additive/online-safe. Duplicate `add_index` on a `t.references` column is a recurring Rails-project bug here — `t.references` already indexes.
- Money (when the wallet lands): integer minor units, append-only double-entry ledger, idempotency keys. No floats, ever.

## Code style

- Rails: rubocop-rails-omakase (hook auto-formats on edit). Services in `app/services` (`Whatsapp::`, `Campaigns::`), thin controllers, jobs idempotent + retryable.
- Specs: RSpec + FactoryBot; behavior-focused (see `spec/jobs/campaign_send_job_spec.rb` for the idempotency pattern). Every bugfix ships with a regression spec.
- Web: semantic design tokens only (`src/app/globals.css`) — Swiss-precision × raspberry pink direction: Archivo + IBM Plex Mono, `#BE1E5E` accent reserved for primary action/live signals, hairlines over shadows, sharp radii, no icon fonts/emoji-as-icons. Every view ships loading/empty/error/success states.
- Vendor masking habit: user-visible copy says "WhatsApp Business Platform", never internal vendor jargon.

## Delegation (Task tool, subagents, teams)

Custom subagents in `.claude/agents/` — use them via the Task/Agent tool instead of doing everything inline:

- `rails-reviewer` — review Rails diffs (correctness, N+1, constraint gaps, job idempotency)
- `spec-writer` — write/extend RSpec for changed code
- `frontend-builder` — Next.js work holding the design direction + full state coverage
- `wa-compliance` — audit features against WhatsApp policy + AU/UK marketing law

**Team patterns:** parallel `rails-reviewer` + `wa-compliance` on any campaign/consent/webhook change; `spec-writer` after any service/job change; `.claude/workflows/review-changes.js` runs the full review team (only when explicitly asked to run a workflow / multi-agent review).

Skills in `.claude/skills/`: `whatsapp-domain` (Cloud API rules + code map — read before touching send/webhook paths), `dev-stack` (run/debug runbook), `db-migrations` (migration checklist).

## Guardrails

- Never commit/push without being asked; never push to main (PRs only).
- `.env*` never committed. Hook blocks `db:drop`/`db:reset` and force-pushes — don't work around it.
- Don't invent Meta API behavior: verify against `docs/RESEARCH.md` or the docs before changing `Whatsapp::Client`.
