# Realtime (Action Cable)

The inbox needs inbound WhatsApp messages and status receipts to appear without
a refresh. This documents the transport those updates ride on, the single
channel that carries them, and the events it emits.

## Shape

```
browser ──HTTPS POST /api/v1/cable_ticket──> Rails            (Authorization: Bearer <session token>)
        <── { ticket, expires_in: 60 } ──────
        ──WSS  /api/cable?ticket=<ticket>───> kamal-proxy ──> Puma / ApplicationCable::Connection
```

Broadcasts originate in the **job** container (`WebhookProcessJob`) and are
delivered to sockets held by the **web** container. They are different
processes, which is what decides the pubsub adapter below.

## Authentication: why a second credential

A WebSocket handshake is a plain `GET` the browser builds itself. It cannot
carry an `Authorization` header — the WebSocket API has no place to put one.
That leaves the URL, and a URL is the worst place in this system for the 30-day
session token: it lands in kamal-proxy logs, cloudflared logs, and any
`Referer` the page emits.

So the socket carries a different credential:

| | Session token | Cable ticket |
|---|---|---|
| Purpose | `User::TOKEN_PURPOSE` | `User::CABLE_TOKEN_PURPOSE` |
| Lifetime | 30 days | 1 minute (`User::CABLE_TOKEN_TTL`) |
| Travels in | `Authorization` header | query string |
| Minted by | `POST /v1/auth/login` | `POST /v1/cable_ticket` (bearer-authed) |

Both are Rails `generates_token_for` tokens over `password_salt`, so a password
change invalidates both. The **purposes are distinct**, which is the load-bearing
part: a ticket cannot be replayed against `/v1`, and a session token cannot open
a socket. A leaked ticket buys under a minute of socket, never a session.

`ApplicationCable::Connection#find_verified_user` mirrors
`ApplicationController#authenticate!`, deliberately: same fail-closed posture,
same operator kill switches (`user.disabled?`, `workspace.suspended?`).

Rejection closes the socket. The client treats that as "ticket expired", mints a
fresh one and reconnects — a rejection is never a dead end for a valid session.

### Kill switches on an open socket

The handshake check happens once; a socket then lives for hours. HTTP does not
have this problem because tokens are stateless and `authenticate!` re-checks on
**every** request — that is the only revocation the scheme has. So
`ApplicationCable::Channel` re-runs both checks on a 5-minute `periodically`
timer, inherited by every channel, and closes the connection with
`reconnect: false` when either flips. Without it, suspending a workspace would
stop its API calls and keep feeding its open sockets.

## Origin checks are not CORS

The browser does not apply CORS to a WebSocket handshake: no preflight, no
`Origin` enforcement. `Rack::Cors` protects nothing here. Action Cable's own
`allowed_request_origins` is the only check, so `config/application.rb` builds it
from the same two variables as `config/initializers/cors.rb`:

- `WEB_ORIGIN` — the canonical web app origin (single value; mailers parse it)
- `CORS_EXTRA_ORIGINS` — comma-separated extras, e.g. a local `apps/web` pointed
  at the deployed API

Let those two lists drift and you get the confusing failure: HTTP calls succeed,
the socket is refused.

## Pubsub: Postgres, not Redis

`config/cable.yml`:

| Env | Adapter | Why |
|---|---|---|
| development | `async` | One process — GoodJob runs `:async` inside Puma — so in-process pubsub is enough and costs no connection |
| test | `test` | Broadcasts captured, nothing delivered |
| production | `postgresql` | The broadcast happens in the job container, the subscriber lives in the web container; `async` is in-process only and would silently deliver nothing across that boundary |

No Redis is introduced — the pubsub uses the database GoodJob already depends
on. `channel_prefix: sandesh_production` namespaces channels so a second
deployment against the same database cannot cross-deliver.

**Postgres caps `NOTIFY` payloads at 8000 bytes**, and the adapter interpolates
the payload straight into the statement, so an oversized broadcast raises rather
than truncates. Broadcast events stay thin: ids and the few fields the UI needs,
never a serialized conversation.

## Channel, streams and events

One channel: `InboxChannel`. It takes no parameters — the streams come from
`current_user` on the connection, so there is nothing a browser can send to
point itself at another workspace. Stream names are built in one place,
`Inbox::Broadcast`.

| Stream | Who subscribes | Carries |
|---|---|---|
| `inbox:workspace:<id>` | everyone in the workspace | every event, while the inbox is **shared** |
| `inbox:workspace:<id>:owners` | owners only | every event, while the inbox is **private** |
| `inbox:user:<id>` | that user | threads assigned to them on a **private** inbox |

A subscriber takes a **superset** of what it may receive, and the broadcaster
picks the targets per event against the workspace's visibility *at that moment*.
The other way round — deciding at subscribe — leaves a socket that opened under
a shared inbox still receiving everything after the owner switches to private.
`Inbox::Broadcast.targets` is a mirror of
`ApplicationController#visible_conversations`; the two must not drift.

Reassignment is the one event that has to reach a stream the thread no longer
belongs to, so `conversation_updated(also_notify:)` adds the previous assignee's
user stream. Without it their list keeps a row they can no longer open.

### Events

Every event is a **notification that something changed, never the thing that
changed**: ids only, and the client refetches through the ordinary authorised
endpoints. That is what keeps payloads clear of the 8000-byte `NOTIFY` ceiling,
and what keeps visibility decided in one place rather than re-derived inside the
broadcaster.

Common fields: `event`, `conversation_id`, `contact_id`, `phone_number_id`, `at`.

| Event | Extra fields | Fired by |
|---|---|---|
| `message.created` | `message_id`, `direction` | `Message` `after_create_commit` |
| `message.status` | `message_id`, `status` | `Message` `after_update_commit`, on a status change |
| `conversation.updated` | — | `Conversation` create, and updates to `assigned_user_id` / `status` / `snooze_until` / `agent_read_at` |

Deliberately silent:

- **Campaign fan-out.** Outbound campaign messages and *all* campaign receipts
  skip the broadcast — a blast would be one `NOTIFY` per recipient, three
  counting receipts, on every agent's socket. An **inbound** message keeps its
  event even when campaign-linked: that is a customer talking.
- **`last_customer_at` / `last_agent_at`.** They move with every message, which
  already broadcasts its own event; announcing both would double every inbound.
- **`Conversation.touch_window`.** An `update_all`, so no callbacks — right, not
  an oversight. The 24h window is a send gate, not a list change.

Hooks sit on the models, not the call sites, because every path that can put a
message in front of an agent (webhook, mock, agent reply, auto-reply) already
funnels through them, and a missed call site is an inbox that silently stops
updating for exactly one path.

Emission is wrapped in `ActiveRecord.after_all_transactions_commit`, so a client
that refetches on an event finds the row the event names. Failures are reported
and swallowed: a realtime hint is a convenience, and losing one must never fail
the send that caused it or hand Meta a non-200 it will retry forever.

Coverage: `spec/channels/inbox_channel_spec.rb` (stream selection, tenancy),
`spec/services/inbox/broadcast_spec.rb` (targeting, payload size, failure
isolation), `spec/services/inbox/broadcast_paths_spec.rb` (which write paths
fire and which stay silent).

## The client

`apps/web/src/hooks/use-inbox-stream.ts`, on top of `@rails/actioncable` and
`src/lib/cable.ts`. It reports two things: *something changed* and *is the
socket up*. Both matter — the second is what slows the fallback poll.

Action Cable's own reconnect is deliberately unused. It replays the URL the
consumer was built with, and that URL holds a one-minute ticket, so every retry
past the first minute would be rejected forever. Instead each attempt mints a
fresh ticket and builds a fresh consumer, backing off 1s → 30s and resetting on
a successful connect. Returning to a backgrounded tab retries immediately rather
than waiting out a backoff the tab spent asleep accumulating.

An event carries ids, so the handler refetches through the ordinary authorised
endpoints — the socket never becomes a second, unguarded way to read data. A
single inbound emits both `message.created` and `conversation.updated`, so the
burst is coalesced into one refetch pass.

**Polling stays.** It is the fallback, not a leftover: 5s list / 4s thread while
the socket is down, 30s for both while it is up. Deleting the polls is a
separate decision, once realtime has run in production for a while.

`NEXT_PUBLIC_REALTIME=off` disables the socket entirely and leaves the fast
polls — the kill switch if realtime misbehaves in front of a customer.

The header shows a small **Realtime** marker while the socket is up, and nothing
while it is down: "Live" already means a real Meta account in this product, and
a fallback working as designed does not deserve an alarm.

## Connections and threads

Channel callbacks run on Cable's own worker pool, not Puma's threads, and each
one checks out an Active Record connection. `config/database.yml` therefore sizes
the pool as `RAILS_MAX_THREADS + CABLE_WORKER_POOL` — sized to Puma alone, a
subscribe raises `ConnectionTimeoutError` under load.

The adapter's `LISTEN` connection sits outside that pool by design
(`ActionCable::SubscriptionAdapter::PostgreSQL` opens its own), so it is not
counted.

On the 2 GiB box: `RAILS_MAX_THREADS: 3` and the default `CABLE_WORKER_POOL` of
4 give a pool of 7 per app container, against `max_connections=40` on Postgres.

## Routing through the tunnel

`config.action_cable.mount_path = "/cable"`. kamal-proxy strips the `/api`
prefix, so the browser connects to
`wss://api-sandesh.businessphonesystem.org/api/cable` and Rails sees `/cable`
(see [`DEPLOY.md`](DEPLOY.md)). The web app builds that URL from
`NEXT_PUBLIC_API_URL`; Rails cannot build it itself, having no knowledge of the
prefix the proxy strips.

Cable pings every 3 seconds, which keeps the connection inside both Thruster's
and Cloudflare's idle timeouts with no extra keepalive.

## Verified

Local, against Puma on the development configuration:

| Case | Result |
|---|---|
| valid ticket, allowed origin | `101 Switching Protocols`, then `{"type":"welcome"}` and pings |
| no ticket | `101`, then `{"type":"disconnect","reason":"unauthorized","reconnect":false}`, closed |
| disallowed origin | `404`, no upgrade |
| expired ticket · api token as ticket · ticket minted before a password change | rejected, by spec |

End to end on the dev box, through Cloudflare → tunnel → kamal-proxy →
Thruster, against `wss://api-sandesh.businessphonesystem.org/api/cable`:

| Case | Result |
|---|---|
| upgrade with an allowed origin | `HTTP/1.1 101 Switching Protocols` with a valid `Sec-WebSocket-Accept` |
| upgrade with a disallowed origin | `404`, no upgrade |
| `POST /v1/cable_ticket` without a bearer token | `401` |

So no hop strips the `Upgrade`: the transport choice holds in production, not
just in theory. Cloudflare proxies WebSockets by default and needed no extra
configuration; the tunnel carries them unchanged.

**Probing it yourself: pass `--http1.1`.** curl negotiates HTTP/2 with
Cloudflare, where `Upgrade` is meaningless, so the origin sees a plain `GET` and
answers `404` — a test artefact that looks exactly like a broken tunnel. Browsers
open WebSockets over HTTP/1.1, so this never affects the product.

```bash
curl -isS --http1.1 -o /dev/null -D - \
  -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
  -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
  -H 'Origin: https://<allowed-origin>' \
  'https://api-sandesh.businessphonesystem.org/api/cable?ticket=<ticket>'
```

Verified end to end against local Puma, over a real socket: login → mint ticket
→ `welcome` → `confirm_subscription` → `PATCH /v1/conversations/:id/status` →

```json
{"event":"conversation.updated","conversation_id":6,"contact_id":14,"phone_number_id":3,"at":"..."}
```

## Testing

`config/environments/test.rb` sets `disable_request_forgery_protection` because
connection specs synthesise a handshake with no `Origin` header. The allowlist
is asserted against the production configuration instead of being exercised
there — see `spec/channels/application_cable/connection_spec.rb` and
`spec/requests/v1/cable_tickets_spec.rb`.

Channel and broadcast coverage: `spec/channels/inbox_channel_spec.rb`,
`spec/services/inbox/broadcast_spec.rb`,
`spec/services/inbox/broadcast_paths_spec.rb`.

## Operating it

| Variable | Where | Effect |
|---|---|---|
| `CABLE_WORKER_POOL` | API (`deploy.yml`) | Cable's worker threads **and** half the Active Record pool. Raising it raises connections per app container |
| `WEB_ORIGIN` + `CORS_EXTRA_ORIGINS` | API | The handshake allowlist. Not CORS — this is the only origin check a socket gets |
| `NEXT_PUBLIC_REALTIME` | web, build time | `off` kills the socket and restores the fast polls. Inlined into the bundle, so it needs a web rebuild |

**Turning realtime off is safe by construction.** The polls were never removed;
the socket only slows them down. Set `NEXT_PUBLIC_REALTIME=off`, rebuild the web
app, and the inbox is exactly what it was before this phase.

Symptoms worth knowing:

- **HTTP works, the socket is refused.** Almost always the origin allowlist —
  `WEB_ORIGIN` and `CORS_EXTRA_ORIGINS` drifting from the origin actually
  serving the app.
- **Sockets connect, nothing ever arrives in production.** Check `cable.yml`
  resolved to `postgresql`. On `async` the broadcast happens in the job
  container and dies there; nothing errors, the inbox just never updates.
- **`ConnectionTimeoutError` on subscribe.** The pool was sized to
  `RAILS_MAX_THREADS` alone somewhere.
- **The socket connects and drops on a loop.** A user was disabled or a
  workspace suspended: the 5-minute kill-switch timer closes with
  `reconnect: false`, and the client's own retry mints a ticket that is refused.
  Working as designed.

### Still to do

- Delete the polls. Deliberately not part of this phase — realtime runs
  alongside them first, and the fallback is what makes that safe.
- No metric counts open sockets or broadcast failures yet; failures are reported
  through `Rails.error` and nothing aggregates them. Phase 7's observability
  work is where that belongs.
