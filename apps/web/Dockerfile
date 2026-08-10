# Production image for the Sandesh web app. Build context is apps/web.
#
#   docker build -t sandesh-web apps/web
#   docker run --rm -p 3450:3450 sandesh-web
#
# NEXT_PUBLIC_API_URL is inlined into the client bundle at build time
# (src/lib/api.ts, src/lib/admin-api.ts), so it is a build arg, never a runtime
# env var — an edge host that injects it as a runtime variable will have no
# effect on an already-built bundle.
#
# The API lives on its own subdomain (the Cloudflare tunnel's destination), so
# the value is absolute and the browser is genuinely cross-origin: the API must
# allow this app's origin via WEB_ORIGIN (apps/api/config/deploy.yml). The /api
# path segment stays because kamal-proxy still routes and strips it.
#
# Changing the API hostname therefore requires a web rebuild, not just an env
# change. Override per environment with --build-arg NEXT_PUBLIC_API_URL=...

ARG NODE_VERSION=22
FROM docker.io/library/node:$NODE_VERSION-slim AS base

WORKDIR /app
ENV NEXT_TELEMETRY_DISABLED="1"


FROM base AS deps

COPY package.json package-lock.json ./
RUN npm ci


FROM base AS build

ARG NEXT_PUBLIC_API_URL="https://api.sandesh.businessphonesystem.org/api"
ENV NEXT_PUBLIC_API_URL="$NEXT_PUBLIC_API_URL" \
    NODE_ENV="production"

COPY --from=deps /app/node_modules ./node_modules
COPY . .

RUN npm run build


FROM base

ENV NODE_ENV="production" \
    PORT="3450" \
    HOSTNAME="0.0.0.0"

RUN groupadd --system --gid 1001 nodejs && \
    useradd nextjs --uid 1001 --gid 1001 --create-home --shell /bin/bash

# `output: "standalone"` traces the exact node_modules subset the server needs;
# public/ and .next/static are excluded from that trace and copied explicitly.
COPY --from=build --chown=1001:1001 /app/.next/standalone ./
COPY --from=build --chown=1001:1001 /app/.next/static ./.next/static
COPY --from=build --chown=1001:1001 /app/public ./public

USER 1001:1001

EXPOSE 3450
CMD ["node", "server.js"]
