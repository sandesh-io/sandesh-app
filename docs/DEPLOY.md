# Deploying Sandesh to EC2 (Kamal 2 + t4g.small)

The whole product runs on **one `t4g.small`** (arm64 Graviton, 2 vCPU, 2 GiB RAM,
30 GiB gp3) in `ap-south-1`, with **no inbound security-group rules at all** —
no public port 22, no public 80/443, no public port for Postgres. Every
administrative connection goes through AWS SSM Session Manager, and user-facing
traffic arrives through a **Cloudflare Tunnel**: `cloudflared` on the box opens
an outbound connection to Cloudflare's edge and forwards requests to
`kamal-proxy` on localhost. TLS terminates at the Cloudflare edge.

The dev box: instance `i-070a7ff6badf75f04` (`sandesh-dev`), Amazon Linux 2023
arm64, security group `sandesh-dev-app` (`sg-0f61ccd93f42ed1ad`, zero ingress /
all egress), IAM instance profile `sandesh-dev-ec2-ssm`
(`AmazonSSMManagedInstanceCore` only).

Going live with Meta (App Review, webhook subscription, quality rating) is a
separate checklist: [`GO_LIVE.md`](GO_LIVE.md).

## What runs on the box

**API only.** The web app does not deploy here — it ships to an edge host
(Cloudflare Pages or similar) separately; the tunnel exposes the backend alone.

Four containers, one `kamal` docker network, one `kamal-proxy`:

| Container | From | Notes |
|---|---|---|
| `kamal-proxy` | Kamal | Owns :80, routes `/api/*` on the API subdomain |
| `sandesh-api-web` | `apps/api` | Thruster + Puma, serves `/api`, runs migrations on boot |
| `sandesh-api-job` | `apps/api` | `good_job start` — campaign sends and cron |
| `sandesh-api-db` | `postgres:16` | Data in a named volume, published to `127.0.0.1` only |

### Routing, and why it matters

**Two hostnames, and they are not the same.** The API answers on its own
subdomain — `api-sandesh.businessphonesystem.org`, the Cloudflare tunnel's
destination (`proxy.hosts` in `apps/api/config/deploy.yml`). The web app is
served separately on `sandesh.businessphonesystem.org`.

`kamal-proxy` serves only `/api/*` on that subdomain, stripping the prefix: the
caller hits `https://api-sandesh.businessphonesystem.org/api/v1/campaigns` and
Rails sees `/v1/campaigns`. Anything outside `/api/*` 404s at the proxy before
it ever reaches the app.

**The browser is cross-origin.** Separate hostnames mean CORS is load-bearing,
not decorative: `WEB_ORIGIN` in `apps/api/config/deploy.yml` must name the web
app's origin exactly, because `config/initializers/cors.rb` allows it and
nothing else. A wrong value blocks every call the app makes. `WEB_ORIGIN` stays
a single value — the mailers parse it to build invite links — so any *further*
browser origin goes in `CORS_EXTRA_ORIGINS` (comma-separated), which is how a
local `apps/web` is allowed to talk to the deployed API.

The web app points at the API with an absolute base URL:

```
NEXT_PUBLIC_API_URL=https://api-sandesh.businessphonesystem.org/api
```

That value is **inlined into the client bundle at build time** (a static export
has no server left to read an environment variable), so it is set in the
Cloudflare Pages project's build environment and nowhere else — a runtime
variable on the edge host does nothing, and changing the API hostname requires a
web rebuild. `apps/web/next.config.ts` fails the Pages build outright when it is
unset, because the fallback in `src/lib/http.ts` is `http://localhost:3451` and
a site built against that is broken for everyone while looking fine in CI.

**No TLS on the box.** `ssl: false`: the Cloudflare edge terminates HTTPS and
the tunnel delivers plain HTTP to `kamal-proxy`'s port 80. (Let's Encrypt could
never issue here anyway — zero inbound ports means the ACME challenge cannot
reach the instance.)

`forward_headers: true` is set for the same reason: cloudflared is the only
thing that can reach port 80, and its `X-Forwarded-For` carries the only copy
of the caller's real IP. Without it every caller shares one bucket in the
per-IP login/signup throttles.

**WebSockets ride the same path.** The inbox holds a socket at
`wss://api-sandesh.businessphonesystem.org/api/cable`; Cloudflare proxies the
upgrade by default and the tunnel carries it unchanged, verified end to end
(see [`REALTIME.md`](REALTIME.md)). Two consequences for this box: the origin
allowlist is Action Cable's own, since **the browser applies no CORS to a
handshake**, and the app container's Active Record pool must cover Cable's
worker threads on top of Puma's (sizing notes below).

**The Meta callback URLs carry both the subdomain and the `/api` prefix:**

- Webhook: `https://api-sandesh.businessphonesystem.org/api/webhooks/whatsapp`
- Deauthorize: `https://api-sandesh.businessphonesystem.org/api/meta/deauthorize`
- Data deletion: `https://api-sandesh.businessphonesystem.org/api/meta/data-deletion`

## One-time setup

### 1. Instance

Amazon Linux 2023 **arm64** (AMI `ami-07bc21e8b40dfc36f` in `ap-south-1`),
30 GiB gp3 encrypted, IMDSv2 required, auto-assign public IP on (safe — zero
inbound rules; the public IP exists only so outbound traffic avoids NAT-gateway
cost), security group with **zero** inbound rules, and the
`sandesh-dev-ec2-ssm` instance profile (`AmazonSSMManagedInstanceCore`).

```bash
aws ec2 run-instances \
  --image-id ami-07bc21e8b40dfc36f \
  --instance-type t4g.small \
  --iam-instance-profile Name=sandesh-dev-ec2-ssm \
  --subnet-id subnet-083ce6368263a35d2 \
  --security-group-ids sg-0f61ccd93f42ed1ad \
  --block-device-mappings 'DeviceName=/dev/xvda,Ebs={VolumeSize=30,VolumeType=gp3,Encrypted=true}' \
  --metadata-options 'HttpTokens=required,HttpEndpoint=enabled' \
  --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=sandesh-dev},{Key=Project,Value=sandesh}]' \
  --profile dev --region ap-south-1
```

Provisioning (Docker + buildx, 2 GiB swap, loopback SSH for Kamal, `kamal` gem,
GitHub Actions runner) runs as one idempotent root script over SSM RunCommand —
no User Data, so it can be re-run on a live box. The swap is not optional:
native gem compilation during image builds peaks above what 2 GiB of RAM alone
survives. The AL2023 `docker` package ships **without** buildx; the script
installs the plugin binary into `/usr/libexec/docker/cli-plugins/`.

### 2. SSM-wrapped SSH

Kamal talks SSH; SSM provides the transport. Install the AWS CLI and the
`session-manager-plugin`, then add to `~/.ssh/config`:

```
Host sandesh
  HostName i-070a7ff6badf75f04
  User ec2-user
  ProxyCommand sh -c "aws ssm start-session --target %h --document-name AWS-StartSSHSession --parameters portNumber=%p --region ap-south-1 --profile dev"
```

(On the box itself — where the CI runner deploys from — `~/.ssh/config` maps
`sandesh` to `127.0.0.1` instead, so the same deploy files work from both
places.)

Every `hosts:` entry and both `builder.remote:` values in the deploy files are
the literal alias `sandesh`. Net::SSH (Kamal) and the docker CLI (remote builder)
both honour `ProxyCommand`, so nothing in the config mentions AWS.

Verification gate — do not continue until this prints a version:

```bash
ssh sandesh docker --version
```

### 3. Ingress — Cloudflare Tunnel

No A record points at the instance and no port opens. Instead:

The tunnel is **remotely managed** (Zero Trust dashboard → Networks → Tunnels),
not driven by a local `config.yml`. The box only holds the connector token:

```
# systemd unit on the box
cloudflared --no-autoupdate tunnel run --token-file /etc/cloudflared/token
```

The public hostname is configured in the dashboard and must route to
**`http://localhost:80`** — kamal-proxy's port, **not** the app container's
3451; the proxy is what applies the `/api` routing and the health check.
Dashboard DNS creates the proxied CNAME automatically.

The equivalent local config, if the tunnel is ever converted to file-managed:

```yaml
tunnel: <tunnel-id>
credentials-file: /etc/cloudflared/<tunnel-id>.json
ingress:
  - hostname: api-sandesh.businessphonesystem.org
    service: http://localhost:80
  - service: http_status:404
```

The hostname must match `proxy.hosts` in `apps/api/config/deploy.yml`
exactly — kamal-proxy routes by `Host` header and 404s anything else.

**Keep the API hostname one label deep.** Cloudflare Universal SSL covers the
apex and `*.businessphonesystem.org` only. A nested name like
`api.sandesh.businessphonesystem.org` gets no certificate and every HTTPS call
dies at the edge with `sslv3 alert handshake failure` before it reaches the
tunnel — the reason this host is `api-sandesh…` and not `api.sandesh…`. Nesting
requires Advanced Certificate Manager.

The tunnel is outbound-only — it fits the same zero-ingress model as SSM.

Verify the whole chain after any hostname change:

```bash
curl -sS -o /dev/null -w '%{http_code}\n' https://api-sandesh.businessphonesystem.org/api/up   # 200
```

200 proves TLS at the edge, the tunnel, kamal-proxy's `Host` match and the
`/api` strip all line up — a request sent straight to the app container would
404, since Rails knows `/up`, not `/api/up`.

### 4. Hostnames

No `TODO(deploy)` markers remain — the values are filled in. What they are, and
where each one lives:

| Value | Where | Set to |
|---|---|---|
| API host | `proxy.hosts`, `apps/api/config/deploy.yml` | `api-sandesh.businessphonesystem.org` |
| Web origin (invite/mailer links + CORS) | `WEB_ORIGIN` / `MAILER_HOST`, same file | `sandesh-app.pages.dev` |
| Extra CORS origins | `CORS_EXTRA_ORIGINS`, same file | `http://localhost:3450` |
| API base URL for the browser | `NEXT_PUBLIC_API_URL`, Cloudflare Pages build env | `https://api-sandesh.businessphonesystem.org/api` |

The registry username is the `sandesh-io` GitHub org. It matters only for
manual deploys, where the GHCR PAT (scope: `write:packages`) belongs to that
account; the CI deploy authenticates with the workflow's own `GITHUB_TOKEN`
instead, so no PAT lives in GitHub secrets.

### 5. Secrets

`apps/api/.kamal/secrets` is committed and contains **only** `$VAR`
indirections. The real values live in `apps/api/.env.production`, which
`.gitignore` already excludes.

```bash
cd apps/api
{
  echo "KAMAL_REGISTRY_PASSWORD=<github PAT, write:packages>"
  echo "SECRET_KEY_BASE=$(bin/rails secret)"
  echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)"
  echo "WHATSAPP_VERIFY_TOKEN=$(openssl rand -hex 24)"
  echo "WHATSAPP_APP_SECRET=<Meta app secret>"
  echo "META_APP_SECRET=<Meta app secret>"
  echo "ANTHROPIC_API_KEY=<key>"
} >> .env.production
bin/rails db:encryption:init   # paste the three AR_ENCRYPTION_* values in as KEY=value
```

> **Back `.env.production` up somewhere other than this laptop, now.**
> `SECRET_KEY_BASE` signs the auth tokens — rotating it logs every user out.
> The `AR_ENCRYPTION_*` keys encrypt `Workspace#access_token` — rotating those
> makes every connected WhatsApp account's stored token permanently
> undecryptable, and reconnecting through Embedded Signup is the only recovery.

```bash
bin/secrets push     # -> AWS SSM Parameter Store (SecureString), then verifies
bin/secrets check    # both homes agree, by digest, exposing neither value
```

Two readable copies are required, not one: Parameter Store **and** a password
manager outside AWS. The GitHub Actions secrets below do not count — they are
write-only, so they can deploy the keys but can never give them back. Custody,
the boot check that refuses to serve on keys that cannot read the data, and the
restore drill: [OPERATIONS.md](OPERATIONS.md#key-custody).

Per-tenant WhatsApp credentials are deliberately **not** here. They arrive via
Embedded Signup and live in workspace columns; `Whatsapp::Credentials` refuses
the ENV fallback in production unless `WHATSAPP_ENV_WORKSPACE_ID` names exactly
one workspace, so a `.env` token can never bleed across tenants.

## Deploying

### CI/CD (the normal path)

Code reaches the box through pull requests only:

1. PR into `develop` — `.github/workflows/ci.yml` must pass (lint, security
   scan, specs, migration replay, web build, both Docker images — the web is
   still built and typechecked in CI even though it does not deploy here).
2. Merge — `.github/workflows/deploy.yml` runs on the **self-hosted runner on
   the box itself** (label `sandesh-dev`) and executes `kamal deploy` for the
   API. The runner holds an outbound-only connection to GitHub, which is how a
   zero-ingress instance receives deploys; no AWS credentials exist in GitHub.

The deploy secrets (`SECRET_KEY_BASE`, `AR_ENCRYPTION_*`, `POSTGRES_PASSWORD`,
`WHATSAPP_*`, `META_APP_SECRET`, `ANTHROPIC_API_KEY`) live in the repo's GitHub
Actions secrets and flow into `.kamal/secrets` via the workflow's `env:` block.
They must match `.env.production` (the manual-deploy source of truth) — same
values, two homes.

First-ever bootstrap of the Postgres accessory is a manual dispatch of the
deploy workflow with the **bootstrap** input ticked (it runs
`kamal accessory boot db`; `kamal deploy` never touches accessories). The
push-triggered runs only ever `kamal deploy`.

### Manual (fallback)

```bash
set -a; source apps/api/.env.production; set +a
cd apps/api && bundle exec kamal deploy
```

Images build **natively on the target** (`builder.remote: ssh://ec2-user@sandesh`).
Emulating arm64 under QEMU on an x86 laptop works but takes an order of
magnitude longer, almost all of it native gem compilation.
The cost is that a deploy competes for RAM with the running app — the swap
absorbs it, but expect the box to be slow for the duration.

`builder.context: .` is set. Kamal's default context is a fresh git
clone of the repository root, which is wrong for a monorepo whose Dockerfile
expects `apps/api` as its context. The tradeoff is that the
working tree is what gets built, so **deploy from a clean tree** — Kamal tags
such images `..._uncommitted_<hash>`, which is the tell.

## Operating

```bash
cd apps/api && bundle exec kamal console
```

| Command | What |
|---|---|
| `kamal logs` / `kamal app logs -r job` | Web or worker output |
| `kamal jobs` | Job counts by class — first stop for a stuck campaign |
| `kamal dbc` | `psql` inside the accessory |
| `kamal app exec --reuse "bin/rails db:migrate"` | Migrate without a full deploy |
| `kamal rollback <version>` | Previous image (`retain_containers: 2`) |

A campaign stuck in `sending` is a worker question before it is a code question:
check `kamal app logs -r job`, then `kamal jobs`.

To reach Postgres from a laptop, forward through SSM rather than opening a port:

```bash
aws ssm start-session --target i-070a7ff6badf75f04 --region ap-south-1 --profile dev --document-name AWS-StartPortForwardingSession --parameters '{"portNumber":["5432"],"localPortNumber":["5433"]}'
```

## Sizing notes

2 GiB is the binding constraint, so the process counts are deliberate:

- `RAILS_MAX_THREADS: 3` on web — Puma threads. The Active Record pool is
  `RAILS_MAX_THREADS + CABLE_WORKER_POOL` (Rails 8.1 spells the pool key
  `max_connections`), so 3 + 4 = 7 per app container: Action Cable's channel
  callbacks run on their own threads and each checks out a connection. See
  [`REALTIME.md`](REALTIME.md).
- `RAILS_MAX_THREADS: 6` on the job role — GoodJob needs headroom above
  `GOOD_JOB_MAX_THREADS` for its notifier, poller and cron listener.
- `GOOD_JOB_MAX_THREADS: 2` — sends are HTTP-bound, so a low count still
  saturates the Graph API without growing the Ruby heap.
- Postgres is capped at 128 MB of shared buffers and 40 connections.
- jemalloc is preloaded in the API image, which matters most for the
  long-lived worker.

No hard container memory limits are set on purpose: an OOM-kill mid-deploy is a
worse failure than swapping. If the box does thrash, the first move is fewer
GoodJob threads, not a bigger instance.

### Backups

The Postgres volume is the only durable state, and it lives on one EBS volume on
one instance. Nothing here backs it up. Before real customer data lands, either
schedule EBS snapshots or move to RDS — a `pg_dump` habit is not a backup story
for consent records that are legal evidence under the AU Spam Act and UK PECR.
