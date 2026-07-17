---
name: dev-stack
description: >
  Run, verify, and debug the Sandesh dev stack (Rails API :3451 + Next.js web :3450 + Postgres +
  GoodJob). Triggers: "run the app", "start the stack", "500 error", "server not working",
  "jobs stuck", "campaign stuck", "internal server error", "verify the change".
---

# Dev stack runbook

## Start

```bash
cd apps/api && bin/dev          # db:prepare first, then puma :3451; GoodJob :async in-process
cd apps/web && npm run dev      # Next.js :3450 (Turbopack)
```

Health: `curl -s localhost:3451/up` · `curl -s localhost:3451/v1/summary` · web `curl -s -o /dev/null -w '%{http_code}' localhost:3450/`

## Debug decision tree

| Symptom | Cause | Fix |
|---|---|---|
| API 500 on EVERY request (incl. summary) | pending migration | `bin/rails db:migrate` (bin/dev does this on boot) |
| API 500 on boot, duplicate migration version | two files, same timestamp | keep the applied one, renumber the other |
| `PG::DuplicateTable`/`DuplicateColumn` on migrate | dup `add_index` on a `t.references` column | delete the redundant `add_index` |
| Campaign stuck in `sending` | jobs not executing | dev: is puma up? (async mode) · prod: is `good_job start` running? Check `good_jobs` table: `GoodJob::Job.where.not(error: nil).last(5)` |
| Web "Internal Server Error" on every route, fast 500 | corrupted Turbopack cache (two `next dev`s) | kill :3450, `rm -rf apps/web/.next`, restart — ONE dev server only |
| Webhook events pile up unprocessed | `WebhookEvent.unprocessed` growing | inspect `processing_error` column; job retries 5× |
| Live sends fail after .env edit | dotenv loads at boot | restart puma |

## Verify a change end-to-end (minimum bar)

1. `bundle exec rspec` green.
2. Boot both apps; drive the affected flow with curl or the UI (campaign create → watch counts move within ~15 s in mock mode).
3. Webhook path: `curl -s "localhost:3451/webhooks/whatsapp?hub.mode=subscribe&hub.verify_token=sandesh-dev&hub.challenge=ok"` → `ok`.
