FROM node:24-slim AS base
WORKDIR /usr/src/app
RUN command -v yarn || npm install --global yarn
# yarn.lock versionado + --frozen-lockfile: el build instala EXACTAMENTE lo
# lockeado y falla si package.json cambió sin regenerar el lock. Sin lock cada
# build resolvía versiones nuevas en silencio (mismo bug que un tag flotante).
COPY package.json yarn.lock ./
ARG NODE_ENV
RUN yarn install --frozen-lockfile --production=false

# Development Stage
FROM base AS development
EXPOSE 3000
# A healthcheck in every stage (friction X31): without one, a crash-looping frontend passes
# `up --wait` as Healthy (E-backend-slot, M11). node:slim has no curl/wget; node 24 has fetch.
HEALTHCHECK --interval=30s --timeout=5s --retries=3 --start-period=30s \
  CMD ["node", "-e", "fetch('http://localhost:3000/').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
CMD ["yarn", "run", "dev"]

# Production Stage
FROM base AS builder
COPY . .
RUN yarn run build

FROM caddy:2.11.9 AS production
# Alpine's published fixes, as in gateway/Dockerfile (since 1.15.1; the reason and the limit are there).
RUN apk upgrade --no-cache
WORKDIR /usr/share/caddy
COPY --from=builder /usr/src/app/dist /usr/share/caddy
COPY --link Caddyfile /etc/caddy/Caddyfile
# Same cadence as the gateway's (gateway/Dockerfile): X31, see the development stage.
HEALTHCHECK --interval=30s --timeout=5s --retries=3 --start-period=5s \
  CMD wget -q -O /dev/null http://localhost/ || exit 1
CMD ["caddy", "run", "--config", "/etc/caddy/Caddyfile"]

