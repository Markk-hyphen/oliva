# backend/Dockerfile: YOUR backend. {{APP_NAME}} was born with its own backend
# (./oliva init --backend=custom, Oliva {{OLIVA_VERSION}}, {{DATE}}).
#
# What Oliva needs from this file, and nothing more:
#   - Three build targets with these exact names: prod, staging, dev. The compose files build
#     them by name. You do NOT write three images: you fill the one stage called `app` below,
#     and the three targets stay one-line aliases of it until you want one of them to differ.
#   - The contract's executables: oliva-migrate in every target; oliva-seed only in staging and
#     dev, never in prod (that is what makes seeding production impossible, not just forbidden).
#   - A server that answers GET /health on port 80, plain HTTP, with JSON, without touching the
#     database, and a HEALTHCHECK that calls it with a tool your image has (the worker and the
#     realtime relay wait for a healthy backend). Oliva tests both on every deploy, before stopping
#     anything.
#
# The contract, clause by clause: docs/oliva/backend-contract.md
# Your card (mark each clause done there): backend/CONTRACT.md
# Test your image against the contract at any time: ./oliva conformance
#
# Until you fill the `app` stage, every build stops right here with a message that points to this
# file. On purpose: an empty backend must never look like a working one.

# ── 1. The one stage you fill ──────────────────────────────────────────────────────────
# Any base works: a language image (python, node, golang…) or an image you already build
# somewhere else (FROM ghcr.io/you/api:1.2 AS app). Replace the two lines below with yours.
FROM busybox:1.36 AS app
RUN echo "backend/Dockerfile is not filled yet: replace the 'app' stage with your backend (the comments at the top of the file say how; the contract card is backend/CONTRACT.md)" >&2 && exit 1
# What a filled stage usually looks like:
#   COPY . /app
#   COPY oliva-migrate /usr/local/bin/oliva-migrate    # applies your schema; exits 0 when it is current
#   EXPOSE 80
#   HEALTHCHECK CMD wget -q -O /dev/null http://localhost/health || exit 1   # a tool your image has
#   CMD ["your-server", "--port", "80"]                # answers GET /health without the database

# ── 2. Oliva's targets: one line each until you need more ──────────────────────────────
FROM app AS prod

FROM app AS staging
# Seeding lives here, never in prod. With nothing to seed, a script that says so and exits 0
# honours the clause. The probes of the contract (oliva-probe, /_oliva/slow) go here too.
#   COPY oliva-seed /usr/local/bin/oliva-seed

FROM staging AS dev
# Development. Give this stage instructions of its own when it needs them (a dev server with
# hot reload, extra tools). docker-compose.override.yml shows how to mount your source.
