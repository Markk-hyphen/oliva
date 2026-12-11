# The backend contract

What any backend in an Oliva app must do, should do, and declares, so that Oliva's
compose files, deploys and checks keep working when the backend is not the default one.
The default backend (Symfony on FrankenPHP, `backend/`) is written to this contract, and
every statement about it below is measured, not intended.

Since 1.12.0. Since 1.13.0 an app can be born with its own backend, declared:
`./oliva init --backend=custom` (see "Your own backend" at the end). From then on every
tool of Oliva knows it, tests it against the clauses below from outside, and says out loud
which of its checks are the backend's own.

## Behaviour, not connectivity

A backend that answers on the right port is **not** a backend that honours this contract.
Every value Oliva hands a backend is a connection, and a connection guarantees nothing about
behaviour:

| Oliva gives | It does not guarantee |
|---|---|
| a name on the app network (`backend:80`) the gateway proxies to | that the server is ready, or that `/health` means anything |
| `DATABASE_URL` | that the schema exists, that migrations ran, or that two runs at once are safe |
| `MERCURE_URL` and a key | that updates are published, or published only after the data committed |
| `RABBITMQ_DSN` | that a worker can read what the backend enqueues |
| `SIGTERM` on every deploy | that the process stops, or stops cleanly |

Each clause below closes one of those gaps. The clauses that, unmet, would let a deploy look
fine while something is lost are mandatory.

## The clauses

**Kind.** *Mandatory*: unmet, a deploy or a check fails (Q3 of the backend-slot epic).
*Recommended*: unmet, it warns; the stack works with less. *Declared*: nothing observable
from outside proves it in general; the backend states it, and Oliva verifies it for the
default at every release.

**Check.** The ids `K1`–`K10` are the assertions of the conformance suite
(`./oliva conformance [image]`, run in CI against the default; see "The conformance suite"
below). A backend that wants to know whether it honours this contract runs the suite against
its image.

| Clause | Requirement | Kind | Check |
|---|---|---|---|
| Image | One image, built from `backend/Dockerfile`, with the build targets `dev`, `prod` and `staging`. The compose files build those targets by name | mandatory | the build (`target stage … could not be found` otherwise) |
| Server | The image's default command serves plain HTTP on `:80` (no TLS: the edge terminates it). `GET /health` answers `200`, `Content-Type: application/json`, with a JSON body, without touching the database or any other dependency, and without authentication. It is the backend's healthcheck: the image declares a `HEALTHCHECK` that calls it with a tool the image has | mandatory | K1, K2; the image gate (before every deploy's `down`, and in `verify`): `/health` with no database, the `HEALTHCHECK` declared and passing inside the image |
| Migrate | An executable `oliva-migrate` in every target. It waits for the database, applies the schema, and exits: `0` when the schema is current (a second run exits `0` and changes nothing), non-zero on any failure, and within 120 s when the database never answers. Two runs at once are safe: at most one fails, and the result is the same as one run's | mandatory | K3, K4, K5; the image gate (present and executable); the one-shot `migrate` service, which every backend-tied service waits for |
| Seed | An executable `oliva-seed` in the `dev` and `staging` targets, **absent from `prod`**. It replaces the database's data with known data (seeding twice leaves the same data, it does not add to it), and exits non-zero when it cannot seed. A backend with nothing to seed ships one that says so and exits `0` | mandatory | K6 (`prod` and `staging`; `dev` is not tested); the image gate (absent from prod, present in staging); `deploy-staging.sh` calls it |
| Signals | On `SIGTERM` the server stops and exits within the grace period (10 s), not by `SIGKILL` | mandatory | K7; the image gate |
| Logs | The server writes to stdout/stderr, requests included; nothing that matters only to a file inside the container | recommended | K9 |
| Database URL | Reads a plain `postgresql://user:password@host:port/db` URL, with no driver-specific parameters | recommended | K8 |
| Trusted hosts | Honours `SYMFONY_TRUSTED_HOSTS` (or its own equivalent): when set, a request with another `Host` is refused | recommended | `env check` (production warns while it is empty) |
| Error envelope | Errors on `/api` are JSON: `{"error": "<message>", "status": <code>}`, the shape of the gateway's own errors | recommended | none yet. **The default does not meet it** (friction X20) |
| Tests | An executable `oliva-test` in the `dev` image (and `staging`, optionally) runs the backend's tests and exits non-zero when one fails | recommended | `./oliva verify` step `tests` and CI run it; absent, both say "no tests declared". The default's runs PHPUnit |
| Probes | In `staging` and `dev` only: `oliva-probe client-ip <peer> <xff>` prints the client address the backend resolves for that peer and header; `GET /_oliva/slow?ms=N` answers `200` after `N` ms | recommended | they let the suite test the two clauses below (D1, D2); the image gate checks they are absent from `prod` |
| Trusted proxies | Takes the client address from `X-Forwarded-For` only when the peer is a trusted proxy (the gateway, on the app network) | declared | gateway half: K10. Backend half: D1, through `oliva-probe` (absent: "declared, not tested") |
| Draining | A request in flight when `SIGTERM` arrives completes before the process exits | declared | D2, through `/_oliva/slow` on the staging image (absent: "declared, not tested") |
| Request isolation | Nothing one request leaves in memory reaches the next one | declared | default: Symfony resets its services between requests; state the app keeps in `static` properties or non-resettable services is the app's |

What each clause means in the default backend, and the details a replacement needs, follow.

### Image and targets

- `dev`: development (the compose override mounts the source; the default runs FrankenPHP in
  worker mode with a file watcher). `prod`: what runs in production. `staging`: production's
  build plus the seed and what it needs. The default's `staging` inherits from `prod` and adds
  `oliva-seed` and its dev dependencies (the fixtures), so they differ only in what `staging`
  adds.
- Oliva builds the same image for every backend-tied service: `migrate`, `backend`, and, with
  their profiles, `worker`, `scheduler` and `realtime-relay`. Each runs another command of
  that image.
- The build receives a named build context `oliva` (Oliva's `scripts/oliva/`): the default
  copies the list of publicly known secrets from it, to refuse them in production.
- Writable paths: the default writes only to `/app/var` (a volume). In production and staging
  the overlays mount `./secrets/jwt` read-only at `/app/config/jwt` into **every** service
  built from `backend/Dockerfile`, and set `APP_ENV`; with `cron`, the scheduler runs
  `supercronic /etc/supercronic/crontab`. A custom image keeps nothing of its own at
  `/app/config/jwt` (an app born custom gets that directory empty: the default's keys are
  not its).

### Server

- `/health` is **liveness**, not readiness: the database stopped, it still answers `200`
  (measured on the default: `{"status":"ok"}`, the container stays healthy). Readiness, "the
  schema is there", is the `migrate` service having exited `0`, which the backend's start
  already waits for. A `/health` that queries the database turns a database blip into an
  unhealthy backend: `up --wait` and every deploy fail, and the services that wait for a
  healthy backend (worker, relay) do not start. K2 rejects it.
- The gateway routes `/api`, `/api/*` and `/health` to the backend; the backend serves
  nothing else to the outside. `/gateway-health` is the gateway's own and never reaches it.
- Image healthcheck in the default: `curl -fsS http://localhost/health`. A backend whose
  trusted-hosts setting refuses `localhost` is never healthy (`env check` errors on such a
  value).
- **The `HEALTHCHECK` is part of the clause** (since 1.13.0). `worker` and `realtime-relay` wait
  for a *healthy* backend: an image without one makes `up` fail with "has no healthcheck
  configured", and a deploy would find out after `down`. The image gate requires it and runs
  it once inside the image, so a check that calls a tool the image does not have (`curl` in an
  image without `curl`) is caught before anything is stopped.

### Migrate

- In the default: wait for the database (retries for about a minute while the host does not
  answer; gives up **at once** on errors waiting cannot fix: wrong password, unknown
  database or role, no `pg_hba` entry), then `doctrine:migrations:migrate --all-or-nothing`.
  On failure, the last line is the driver's own error.
- "Safe twice at once" holds in the default without a lock because Postgres DDL is
  transactional and the whole run is one transaction: one run wins, the other exits
  non-zero, nothing is half-applied, a third run exits `0`. It does **not** hold for a
  migration that opts out of transactions (`isTransactional(): false`,
  `CREATE INDEX CONCURRENTLY`): that is the app's responsibility.
- It runs on every `docker compose up`, so a migration added in dev is applied by the next
  `up`. Nothing else migrates: not the server, not the worker, not the relay.

### Seed

- In the default: `doctrine:fixtures:load --group=<group>`, the group being
  `OLIVA_SEED_GROUP` or else the environment (`dev`, `staging`). Fixtures purge first: the
  data is **replaced**, and the command's first line says so.
- The guard is structural: the `prod` image has neither `oliva-seed` nor the fixtures bundle
  (`composer --no-dev`). Seeding production is impossible by construction, not forbidden by a
  switch. A replacement keeps it that way: no seed entrypoint in `prod`, not one that refuses.

### Signals

- In the default: the server stops in well under a second (measured 0.1–0.3 s), exit `0`. The worker finishes the message
  in hand and exits; a handler longer than `WORKER_STOP_GRACE_PERIOD` (default `10s`) is
  killed and its message redelivered (delivery is at least once). The relay stops between
  updates.
- A process that is PID 1 and installs no handler ignores `SIGTERM`: every deploy then waits
  10 s and kills it. That was the default's worker and relay until 1.11.0.
- **Draining (D2)** is measured on the staging image: `GET /_oliva/slow?ms=5000`, `SIGTERM` one
  second in, the request must complete. The default drains (measured: the request completed,
  the server stopped about 4 s later). It assumes staging runs the same server as prod: true
  for the default (its staging is built from prod) and for the scaffold of `--backend=custom`
  (its targets are aliases of one stage). When prod and staging start different commands, the
  suite says so on every run (`D2x`): D2 may not hold in prod.

### Database URL and charset

`DATABASE_URL` is `postgresql://…` with nothing after the database name since 1.12.0. libpq
(`psql`, and most non-PHP drivers) refuses Doctrine's `?serverVersion=…`, so a URL with it
works only for the default. The default sets the server version and `charset: utf8` in
`doctrine.yaml`. Without an explicit charset a client takes the cluster's default
`client_encoding`: UTF8 on Oliva's Postgres, possibly something else on a managed one, so a
replacement sets its client encoding to UTF8 itself.

### Trusted proxies and hosts

- The gateway is the backend's only client from outside. Its trust depends on the topology:
  a standalone production stack trusts no proxy at the gateway (`127.0.0.1/32`: it is the
  edge, a forged `X-Forwarded-For` is dropped); the shared-infra overlay trusts the private
  ranges (the edge proxy is in front); dev trusts the private ranges. `env check` warns when
  a standalone production gateway is widened again.
- The default backend trusts `PRIVATE_SUBNETS` (`SYMFONY_TRUSTED_PROXIES`, baked in the
  image) and the headers `for`, `port`, `proto`. Never set `SYMFONY_TRUSTED_HEADERS`.
- Known limit: in shared infra, any container of any app on `data_net` is inside the private
  ranges and can reach the backend directly with a forged header. Every app has the same
  owner today; it is a threat-model note, not a fix.
- **The backend half (D1)** is tested through `oliva-probe client-ip <peer> <xff>` in the
  staging image: from a private peer the header's address, from a public one the peer's own.
  An exec, not a request: inside a Docker network no peer can have a public address. The
  default's probe boots the app's kernel, so it tests the framework with the app's real
  configuration. **Its limit:** code in `public/index.php` (or a listener that changes trust
  per request) is not run by it; the suite warns when `public/index.php` calls
  `setTrustedProxies` (`D1x`). A replacement's probe tests what it exercises, no more.
- `SYMFONY_TRUSTED_HOSTS` is empty by default (any `Host` accepted). Absolute URLs (a reset
  link, a redirect) are built from `Host`, so production should set it, and it must accept
  `localhost` (the healthcheck): `'^(localhost|example\.org)$'`.

### Error envelope

The gateway answers its own `502`, `503` and `504` on `/api*` and `/health` (backend down or
not answering) as `application/json`, `{"error":"backend unavailable","status":502}`. A `5xx`
the backend itself returns passes through untouched.

The backend's own errors are the backend's. The recommended shape is the gateway's, so a
frontend parses one envelope. **The default backend returns HTML** for its own errors in
production (`404` on `/api/nope`: `text/html`, Symfony's error page, even with
`Accept: application/json`), because it ships no serializer. Friction X20.

## Backend-tied slots

The database, the queue, the worker, the scheduler and the relay are spoken to by the
backend's own code. They follow the backend's state: a replaced backend replaces them or
runs without them (Q2 of the backend-slot epic).

### Database

Postgres 15 or later, with the `vector` extension available (the default's first migration
creates it; in shared infra, provisioning creates it, since the app's user is not a
superuser). One database per app and per environment. Oliva does not size connections: on a
shared Postgres, every backend's connections count against one server's limit.

**The schema is implementation, not contract.** It belongs to the backend that writes it:
the default's Doctrine mappings and migrations are not something a replacement inherits.
**Replacing the backend is a choice made when the app is born, not a migration path:** a
replacement starts from an empty database, or brings its own way to move the data.

### Queue and worker

Declared, not portable. The default enqueues with Symfony Messenger and **no serializer is
configured, so messages are PHP-serialized** (`PhpSerializer`): only a PHP Messenger consumer
built from the same code can read them. The `worker` service is therefore the default
backend's worker. A custom backend declares in its card whether it uses queues
(`Uses queues: yes|no`); with `yes`, the `queues` profile runs `oliva-consume` from its image
(its own consumer) on `RABBITMQ_DSN`, and every queue check applies to it as to the default
(no worker, a shared vhost, staging on production's queues). A consumer outside the stack is
declared with `OLIVA_QUEUE_CONSUMER=external` in `.env`, announced on every run. One vhost
per app and per environment on a shared broker, whatever the backend.

### Scheduler

The `scheduler` service runs `backend/scheduler/crontab` with supercronic from the backend
image, so its commands are the default's (`bin/console …`). A custom backend declares it
(`Runs scheduled tasks: yes|no`); with `yes`, the `cron` profile runs
`supercronic /etc/supercronic/crontab` from its image, both in it. `yes` with `cron` off stops
a deploy.

### Realtime

A backend publishes to the hub by **HTTP `POST` to `MERCURE_URL`** with a JWT signed with
`MERCURE_JWT_SECRET` (HS256, claim `mercure.publish`), or does not publish at all. The hub is
its own service (`realtime`) and does not care what publishes.

The default does not post inline: it dispatches a Mercure `Update` to a Doctrine transport
in its own database, and `realtime-relay` (PHP, the same image) posts it. So an update
dispatched inside a transaction exists only if the data committed, and a hub down for a
while delays events instead of losing them. A replacement gets none of that for free: the
relay reads PHP-serialized rows. A replacement that wants the same guarantee writes its own
outbox.

**Two profiles since 1.13.0:** `realtime` is the hub, `realtime-relay` the relay. The default
publishing through the bus needs both (`COMPOSE_PROFILES=realtime,realtime-relay`); the realtime
guard says so when the relay is missing, and a relay with no hub is an error for any backend.
A custom backend that declares `Publishes realtime: yes` and posts straight to `MERCURE_URL`
needs the hub only; one that hands its updates to a relay turns on `realtime-relay` and ships
`oliva-relay`.

## Combinations

What each pairing of the backend's state and a backend-tied slot means. *Default* is Oliva's
backend; *replaced* is any other that honours the mandatory clauses.

| Backend | Database | Queue + worker | Scheduler | Realtime publishing |
|---|---|---|---|---|
| default | Oliva's Postgres, or external (shared infra) | default worker (`queues`), or a declared external consumer | default (`cron`) | through the relay (`realtime` + `realtime-relay`) |
| custom | any Postgres ≥ 15; the schema is the custom backend's | its own `oliva-consume` (`queues`), declared in the card; the default worker cannot read its messages | its own `supercronic` + crontab (`cron`), declared | direct `POST` + JWT to the hub (`realtime`), its own relay (`realtime-relay`), or none |

A replaced backend with the default worker, scheduler or relay is not a valid combination:
they run the default's code against a schema and messages they do not know.

**Absent** (since 1.15.0): an app with no backend (`./oliva init --backend=absent`) has no database, queue, scheduler
or hub either; a combination that keeps one of them is refused at birth, naming the flag to change. Under any present
backend, the queue, the scheduler and the hub may each be absent (`--<slot>=absent` at birth, `./oliva slot` after),
and every check of this contract that needs them says `SKIP (<slot> absent)`. A custom backend needs a database.

**Kinds.** A *kind* is another implementation of a slot shipped by Oliva: its files, materialized at birth, merged on
every sync, held to this contract and to a net of its own (dependencies, CVEs, base images, end of life). There is
no official kind yet: the mechanism ships with 1.16.0 and is proven by a test kind; official ones are taken on one
at a time, when their net is sustainable and a community stands behind them (`docs/roadmap.md`, "Official kinds: an
open track").

## CORS

None needed: the frontend, the backend and the hub are served under one origin by the
gateway. A backend that adds CORS headers widens what other origins can do and is not asked
to.

## The conformance suite

`./oliva conformance` builds this checkout's `prod` and `staging` backend targets and tests
them; `./oliva conformance <prod-image> --staging <staging-image>` tests any other backend.
It needs nothing from the backend's code: it runs the image and makes HTTP requests.

- **The prod image is built through Compose** (since 1.13.0): the image tested is the image
  `verify` and the deploys build. Compose labels its images and the labels change the ID, so a
  plain `docker build` of the same target was another image.
- **The verdict is kept** in `.oliva/conformance-state` (gitignored): verdict, date, the tested
  image's **ID**, one line per assertion. `./oliva verify` (custom backend) and `doctor` read it
  for the prod image at hand: conformant for this image, a failed mandatory clause, or not
  tested for this image (a new build is never taken for a tested one).

- **The harness** is a throwaway stack (`scripts/oliva/conformance.compose.yml`) under its own
  project name, `<app>-conformance`: a Postgres, the image under test, Oliva's gateway, and a
  probe container every request comes from. It publishes no host port, so it runs next to a
  dev stack, and it is always removed, volumes included. It never reads the app's `.env`: the
  backend gets `.env.example` with every generated secret of the manifests freshly made, then
  `.env.backend`, as a real stack would.
- **The gateway's trust (K10)** is read from what `compose/gateway/prod.yml` and
  `compose/gateway/shared.yml` ship, not from this host's `.env`.
- **Output:** one line per assertion, `PASS`, `FAIL` (mandatory, with the reason), `WARN`
  (recommended), `SKIP` (not tested, and why), `DECLARED`. Exit `0` when every mandatory
  assertion passed, `1` when one failed, `2` when none failed but one was not tested (for
  example K6's staging half, without `--staging`).
- **`--db-url-suffix '?k=v'`** for a backend that cannot read a plain URL: the other clauses get
  tested, and K8 is reported unmet. **`--keep`** leaves the harness up to look at it;
  **`--down`** removes it (and a harness left by a killed run).
- **One run at a time per app.** A harness already there is refused, never taken down: it may
  be another run in progress. An interrupted run (Ctrl-C, a cancelled CI job) prints
  `INTERRUPTED: no verdict`, exits `130` (`143` on SIGTERM) and removes the harness.
- **D1 and D2** (since 1.13.0) run when the staging image offers the probes; a probe that is
  offered and fails is a mandatory failure; an absent one is reported "declared, not tested"
  on every run, never as passed. `D1x` and `D2x` are the two warnings of their limits.
- **Time:** about a minute and a half on the default (measured 74–85 s with its images built).
  Most of it is K5's unreachable database, which the default retries for about a minute by
  design; it runs in the background while the other assertions do.
- **Every assertion can fail.** Each one was run against a backend broken on purpose, and
  failed: a `/health` that queries the database (K2, also with the default's own PHP), a
  migrate that is not idempotent or that races (K3, K4), that exits `0` on an error or never
  gives up (K5), a production image with a seed, a seed that adds instead of replacing (K6), a
  PID 1 that ignores `SIGTERM` (K7), a silent server (K9), a gateway whose standalone trust
  was widened or whose shared-infra trust was narrowed (K10). A conforming backend written in
  Python passes all of them, which is what "the same for any backend" means.

Not tested by the suite: a migration that fails on its own SQL (the suite cannot write one
into an image it did not build), the seed in `dev`, the error envelope, request isolation, and
trusted proxies or draining when the probes are absent.

## Your own backend (`backend=custom`, since 1.13.0)

**The price, said plainly.** Bringing your own backend is supported, and it has a cost you
should know before choosing it:

- **Yours from then on:** everything inside `backend/`: the backend's dependencies and their
  security updates, its tests, its schema and migrations, the safety of its seed. Oliva's
  dependency cycle, CVE audit and syncs do not reach inside it. A sync never writes in
  `backend/` nor in `.env.backend` (since 1.15.0) (the slot rule of `sync.sh`,
  `scripts/oliva/slot-paths.txt`): what Oliva changed there is listed, not applied.
- **Still Oliva's:** the gateway (routing, security headers), the database and the broker,
  deploys and staging, and testing your backend **from outside** against this contract: the
  image gate on every deploy, before anything is stopped, and `./oliva conformance`.
- **Out loud:** the checks that read the default's PHP (Doctrine, PHPUnit, the PHP version,
  FrankenPHP's worker mode) say `SKIP <check> (backend=custom: outside Oliva's net)`, and
  `verify` closes naming them. They are not broken and not yours to fix.
- **A birth choice:** going back to the default backend later means a new app, since the
  schema and the data belong to the backend.

**The path.**

1. `./oliva init "My App" --backend=custom` (not with `--demo`, which publishes from the
   default's PHP). The default backend is left out: `backend/` holds a one-stage
   `Dockerfile` (fill the stage `app`; `prod`, `staging`, `dev` are one-line aliases of it
   until you want them to differ; until filled, every build stops with a message pointing to
   it) and the card, `backend/CONTRACT.md`. The marker `.oliva-app` says `backend=custom`.
   `.env.backend` loses the default's FrankenPHP/Caddy variables; `env init` leaves out the
   default's `APP_SECRET`, `JWT_PASSPHRASE` and JWT keys (your backend's own variables go in
   the app's `env.manifest`). The backend's dev setup is `compose/backend/dev.yml` (since
   1.14.0; the dev override's backend blocks before), **the app's file** in a custom app: a
   sync never writes it. It holds only the five services that run the backend image (`migrate`,
   `backend`, `worker`, `realtime-relay`, `scheduler`), with no PHP mounts; mount your source
   for hot reload in the long syntax with `create_host_path: false`, as the comments in it
   show. Your other services (a cache, a search engine) go in `compose.app.yml`, dev-only ones
   in `compose.override.yml`: "The app's compose layer" in `agent-guide.md`.
2. Fill the card: each clause's `Status: pending` becomes `done` once the backend honours it,
   and the three declarations (`Uses queues`, `Publishes realtime`, `Runs scheduled tasks`)
   get `yes` or `no`. The tools read it: a missing or unreadable card stops `verify` and the
   deploys; a clause still pending warns on every run; a declaration that does not match the
   profiles is an error (`yes` with the profile off) or a warning (`no` with it on).
3. `./oliva conformance`, then `docker compose up -d --wait` and `./oliva doctor`.

An app that already replaced its backend by hand declares it with
`./oliva init --adopt --backend=custom` (the marker line and the card, nothing deleted). It is
refused when `backend/` is still the default: turning an app with data into another backend is
not a declaration.

## What Oliva does not see

- **Inside a custom backend:** its code, its dependencies, its tests beyond `oliva-test`, its
  schema. Oliva sees the image from outside and what the card declares.
- **The probes' limits:** D1 does not run `public/index.php`; D2 is measured on staging. Both
  are warned about when they may matter.
- **A backend outside the stack** (`GATEWAY_BACKEND_UPSTREAM` pointing elsewhere;
  `STAGING_GATEWAY_BACKEND_UPSTREAM` on staging, which never inherits production's) is inferred,
  not declared, and Oliva's own backend keeps running and migrating next to it; `env check`
  warns about that on every run. Declaring it, with no backend in the stack at all, is later
  work (the `absent` state).
