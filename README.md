# Sandesh — सन्देश

WhatsApp marketing for AU/UK audiences, on the official rails: **WhatsApp Business Platform (Meta Cloud API)**. No unofficial APIs, no ban roulette — approved templates, opted-in audiences, consent evidence built in (AU Spam Act / UK PECR).

Research: [docs/RESEARCH.md](docs/RESEARCH.md) · Conventions: [CLAUDE.md](CLAUDE.md)

## Stack

| App | Tech | Port |
|---|---|---|
| `apps/api` | Rails 8.1 (API-only) · PostgreSQL 16 · GoodJob · RSpec | :3451 |
| `apps/web` | Next.js 16 · TypeScript · Tailwind v4 | :3450 |

## Run

```bash
# API — creates/migrates/seeds DB on first boot
cd apps/api && bin/dev

# Web
cd apps/web && npm install && npm run dev

# Tests
cd apps/api && bundle exec rspec
```

Mock mode is the default — the full campaign lifecycle (send → delivered → read → reply → STOP opt-out) is simulated through the same code paths as live. For live sends, copy `apps/api/.env.example` → `.env`, fill the Meta credentials, restart.

## What's built

- **Domain**: workspaces, contacts (consent ledger fields), templates (Meta category rules enforced), campaigns (opted-in audience only), messages (forward-only status), idempotent webhook events
- **Pipeline**: `CampaignDispatchJob` → per-contact `CampaignSendJob` (idempotent, consent re-checked) → receipts via Meta webhook or mock simulator — all through GoodJob
- **Webhook endpoint**: `/webhooks/whatsapp` — verify handshake, SHA-256 dedupe, async processing, STOP handling
- **Claude Code tooling**: `CLAUDE.md`, skills (`whatsapp-domain`, `dev-stack`, `db-migrations`), subagents (`rails-reviewer`, `spec-writer`, `frontend-builder`, `wa-compliance`), safety + autoformat hooks, `sandesh-review` team workflow

## Design direction (web)

Swiss-precision × raspberry: Archivo + IBM Plex Mono, blush paper, one raspberry `#BE1E5E` signal color, hairlines over shadows, numbered mono nav. Tokens in `apps/web/src/app/globals.css`.
