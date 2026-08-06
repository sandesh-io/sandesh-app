# Asset graph — `Workspace → Business → WABA → Phone`

Meta's own ownership chain, as rows. A workspace belongs to a Meta Business
Manager account, which owns one or more WhatsApp Business Accounts (WABAs),
each of which holds phone numbers. Sandesh used to flatten that whole chain
into columns on `workspaces` — which works exactly until a customer has two
WABAs, at which point there is nowhere to put the second token.

Phase 1 (this document) makes the chain real so that a second WABA is a row
insert rather than a redesign.

## Tables

| Table | Holds | Key columns |
|---|---|---|
| `meta_businesses` | Business Manager account (`owner_business_info`) | `meta_business_id` (unique), `verification_status` |
| `wabas` | WhatsApp Business Account | `waba_id` (unique), `access_token` (encrypted), `connection_status`, `primary` |
| `phone_numbers.waba_id` | which WABA a line hangs off | nullable FK |

Two things the column names invite you to misread:

- `wabas.waba_id` is **Meta's** string id. `phone_numbers.waba_id` is the local
  FK (a bigint) to the `wabas` row.
- `wabas.meta_business_id` is the local FK to `meta_businesses`.
  `meta_businesses.meta_business_id` is Meta's string id.

`wabas.connection_status` mirrors the `workspaces` CHECK list verbatim —
`not_connected | connecting | connected | connection_lost | disconnected`. The
two describe the same lifecycle and must never drift.
`meta_businesses.verification_status`: `unknown | not_verified | pending |
verified | failed`.

One primary WABA per workspace, enforced by a partial unique index
(`index_wabas_one_primary_per_workspace`) rather than a validation — two
concurrent connects would both pass a validation.

## Why the token moved

Meta scopes the access token to the **WABA**, not to the business and not to
the workspace. A workspace holding two WABAs holds two tokens, so the token
lives on the `wabas` row and `Whatsapp::Credentials` resolves it from there.

Resolution order, per field:

```
phone_number.waba → workspace.primary_waba → workspaces column → ENV
```

with two fail-closed cut-offs, both about never borrowing another asset's
identity:

1. **Only the DEFAULT line** may fall back to the workspace column / ENV for its
   `phone_number_id`. A further line with no Meta id resolves to nothing
   (`configured?` false) rather than silently sending through the default
   number. (Pre-existing rule — see `docs/MULTI_NUMBER.md`.)
2. **Only the PRIMARY WABA** may fall back to the legacy workspace columns / ENV
   for its token. Those columns hold the primary WABA's token — that is where
   the backfill came from — so a second WABA falling back would send on the
   first WABA's account, under its quality rating, on its bill.

## Migration strategy — three steps, never one

**Step 1 — add + backfill.** `db/migrate/20260806120000_create_asset_graph.rb`.
Creates the tables and backfills one `Waba` (+ `MetaBusiness` where Meta gave us
one) per connected workspace from the existing columns, then points every
existing `phone_numbers` row at it. `workspaces` columns stay authoritative.
Zero behaviour change. Idempotent; safe to re-run.

**Step 2 — dual-write, read-new.** *(shipped with step 1)*
`Meta::EmbeddedSignup` and `Meta::MockEmbeddedSignup` write the graph rows *and*
the legacy columns. `Workspace#connection_lost!` mirrors onto the primary WABA.
Readers move to the graph behind the fallback chain above, so a missed call site
degrades to today's behaviour instead of failing:

- `Whatsapp::Credentials.for(workspace, phone_number:)` — token and WABA id
- `Whatsapp::PhoneNumberSync` — syncs against the primary WABA's own token
- `WebhookProcessJob#process_account_change` — `Waba.find_by(waba_id: entry.id)`
  first, legacy `Workspace.find_by(waba_id:)` second. **Both fail closed** — no
  match means drop the event, never guess a tenant.
- `Meta::EmbeddedSignup#claim_conflict` — checks `Waba` as well as `Workspace`;
  the unique index stays the backstop, not the gate.

**Step 3 — stop writing legacy. NOT DONE.** Gated on the full spec suite being
green on step 2 *and* production data verified backfilled. Only then do the
`workspaces` credential columns become read-only back-compat, exactly like
`workspaces.mode` already is. Until that happens, treat the columns as live.

## Invariants

- A connected workspace has exactly one `Waba` with `primary: true`.
- Every `phone_numbers` row on a connected workspace has `waba_id` set.
  Defaulted in `PhoneNumber`'s `before_validation` (`||=`, so a line explicitly
  placed on a second WABA keeps it) rather than at each call site.
- A WABA id never moves between tenants. `Waba.record_connection!` and
  `MetaBusiness.record!` return `nil` when the id is held by another workspace
  rather than reassigning it.
- Destroys degrade, never cascade: `Waba has_many :phone_numbers,
  dependent: :nullify`, `MetaBusiness has_many :wabas, dependent: :nullify`. A
  line outlives the WABA row it pointed at; losing the line would take its
  threads and history.
- An agency may legitimately put two workspaces behind one Business Manager. The
  second workspace's WABA simply carries no `meta_business` — the connection
  still works.

## Specs

- `spec/models/waba_spec.rb` — claim rules, primary assignment, reconnect
- `spec/db/asset_graph_backfill_spec.rb` — the migration's backfill, idempotency
- `spec/services/whatsapp/credentials_spec.rb` — "WABA resolution", including
  the second-WABA-never-borrows-the-first's-token case
- `spec/services/meta/embedded_signup_spec.rb` — "the asset graph"
- `spec/jobs/webhook_account_events_spec.rb` — "routing by the asset graph"
