---
name: db-migrations
description: >
  Migration + schema checklist for Sandesh (Postgres 16, Rails 8.1). Read before writing ANY
  migration or changing column types/constraints/indexes. Triggers: "migration", "add column",
  "add table", "index", "constraint", "schema change".
---

# Migration checklist

## Non-negotiables

- Enums = string column + CHECK constraint + model constant. All three change together.
- `NOT NULL` on everything that must exist; FKs with `foreign_key: true` always.
- Idempotency/uniqueness in the DB: unique index, not app-level `validates_uniqueness_of` alone
  (see `messages.wa_message_id`, `webhook_events.dedupe_key`, `contacts (workspace_id, wa_id)`).
- `t.references` **already creates an index** — a separate `add_index` on the same column is the
  recurring dup-index bug in this codebase family. Don't.
- Timestamps: `datetime` (Rails maps to `timestamptz` semantics via config) — never store local time.
- Money (future wallet): `bigint` minor units + append-only ledger table protected from UPDATE/DELETE. Never float/decimal-as-float.

## Online-safety (matters once prod exists)

- Additive first: add nullable column → backfill in batches → add NOT NULL via CHECK `NOT VALID` → `VALIDATE`.
- New index on a big table: `algorithm: :concurrently` + `disable_ddl_transaction!`.
- Renames/drops: expand → migrate readers → contract, across separate deploys.

## Workflow

1. Write migration; `bin/rails db:migrate` immediately (pending migrations 500 the whole API).
2. Check `db/schema.rb` diff is exactly what you intended.
3. `bundle exec rspec` — constraint changes usually need factory updates.
4. Rollback check: `bin/rails db:rollback && bin/rails db:migrate` must both succeed.
