# Oliva

**A webapp starter that keeps improving the apps built on it, and that an agent can operate without anything failing silently.**

Most starter kits are a snapshot: you copy them on day one and they stop helping you on day two. Oliva is versioned like a library. Every app built on it pulls each new release with one guided command, so a security fix or a deploy fix made once in Oliva reaches every app. And it is designed for whoever is actually at the keyboard today, which is often an AI agent: every mistake that used to be silent now stops with a message that names the fix.

It ships with a default stack that is already wired together, passing CI and patched: Symfony on FrankenPHP, Vite, PostgreSQL with pgvector, Mercure, RabbitMQ and a scheduler. Every piece is a **slot** with a written contract, and the backend can already be replaced by your own, declared and tested from outside.

**At a glance**

- 🔄 **Apps stay current.** `./oliva sync` brings each release into an app, every conflict classified, the upgrade notes shown before you merge.
- 🛑 **No silent failures.** Guards sit where the agent acts (scripts, deploys, CI) and name the fix: a deploy whose new image does not build or fails the image gate never stops the running app, and a secret left in a tracked file turns `verify` and CI red.
- 🩹 **Patched by default.** A dependency cycle and a CVE audit on their own clocks: packages, base images and the compiled runtime.
- 🧩 **Bring your own backend.** `./oliva init --backend=custom`: any language, held to the same contract, tested on every deploy before anything is stopped.
- 🖥️ **Several apps on one small server.** Nothing is named globally; staging is one more app on the same host.
- 🤖 **Agent-first, vendor-neutral.** `AGENTS.md`, one CLI (`./oliva`), and a read-only `doctor` to start every session.

> **Honest scope.** Oliva is built and maintained by one developer working with AI agents, to run a handful of real apps on shared infrastructure. It solves *that* problem well and promises nothing beyond what is written here. Some operational docs are in Spanish, the maintainer's language; this README and the roadmap are in English. Contributions are welcome, most of all official backends and frontends for stacks you know well (see [Where it's heading](#where-its-heading)).

---

## What makes it different

### 1. Apps stay current after day one

Each app is its own repo, with a git remote called `oliva-upstream` pointing here. When Oliva ships a version, the app pulls it:

```bash
./oliva sync check    # how far behind am I, plus the upgrade notes I haven't applied
./oliva sync start    # branch + merge Oliva, every conflict classified
./oliva sync locks    # regenerate composer.lock / yarn.lock without dragging the app's own deps
./oliva sync verify   # the full smoke test before merging to main
```

Four things make this hold up over time instead of rotting into a 19-conflict merge:

- **File ownership.** [`scripts/oliva/owned-paths.txt`](scripts/oliva/owned-paths.txt) says which files belong to Oliva (Dockerfiles, compose files, scripts, CI). An app doesn't edit them. If it needs something different, that becomes an option in Oliva and ships to every app. `sync start` tags each conflict `[OLIVA]`, `[LOCK]` or `[MANUAL]`, and reports *drift*: Oliva files the app edited anyway.
- **The app's identity is the app's.** Its `README.md`, `AGENTS.md`, log and glossary are restored after every merge, so a sync never touches them. A backend the app brought itself (`backend=custom`) is treated the same way: Oliva lists what it changed in its own backend, and applies none of it.
- **One channel to every app.** [`docs/oliva/UPGRADING.md`](docs/oliva/UPGRADING.md) holds the per-version notes an app must act on, each labelled with where it is done (in the merge, locally, on each host) and, when it can be checked, the guard that keeps reminding until it is. `./oliva release` refuses to cut a version without its section.
- **Extension points instead of edits.** The most common reason to touch an owned file (an extra PHP extension) has its own app-owned file, `backend/php-extensions.txt`, which Oliva never changes.

It's pull, not push: Oliva doesn't know its apps exist and holds no credentials to them. The full system is in [`docs/oliva/actualizaciones.md`](docs/oliva/actualizaciones.md).

### 2. No silent failures, for humans and agents

A failure that makes no noise is treated as a bug in Oliva, not in whoever triggered it. People who build by prompting an agent are included on purpose: the inattention is real and inevitable, and catching it works better than scorning it. In practice the reader is often the agent itself, so the guards live where it acts, in the scripts it runs and in CI, and each message names the fix.

Some of what is loud today:

| Silent before | Loud now |
|---|---|
| A deploy that builds a broken image after stopping the running app | the deploys build first, then run an **image gate** on the new image (every command present, `/health` answering with no database, its `HEALTHCHECK` passing, `SIGTERM` honoured) and only then stop anything |
| A failed migration deployed as "OK" while the backend restart-loops | migrations run in a one-shot `migrate` service; the deploy waits for every service to be healthy and shows the error |
| Secrets committed in a tracked file, overriding the ones you set in `.env` | `./oliva env check` reads what Compose *resolves*: red in `verify` and CI, and a production deploy aborts before stopping anything |
| A service running on a placeholder or a publicly known secret | same check; in production the backend refuses to start |
| Changing the JWT passphrase without re-encrypting the key (every login fails, nothing at boot) | `./oliva env init` re-encrypts the key; `env check` verifies it opens |
| Messages routed to a queue that nothing consumes | `verify` and the deploys stop when no worker would read them, or when it would read another app's on a shared broker |
| Staging's worker quietly consuming production's messages | the staging deploy refuses a broker and vhost shared with production |
| Realtime updates piling up because the hub or its relay isn't running | the realtime guard stops a deploy, naming the missing profile |
| A bind mount of a path that doesn't exist, turned by Docker into an empty root-owned directory that hides the image's files | Oliva's mounts never create their source; `bind_guard` reports missing sources and the directories Docker already made |
| A cron job that never runs because the `cron` profile isn't active | the deploy scripts warn when the crontab has jobs and the profile is off |
| `composer update` silently jumping a major | every constraint must have a ceiling, enforced before each update and in CI |
| Rebuilding with a patched PHP while the old binary keeps serving | `verify` fails if the running PHP isn't the pinned one |
| A deploy that takes over another app's containers on the same host | the project guard aborts before `down`/`up` |
| A release with nothing telling the apps what changed | `release` refuses without an `UPGRADING.md` section |
| Forgetting that a dependency or security cycle is due | `./oliva doctor` says so every session |

Guards cost nothing when they don't apply: an empty crontab or no PHP extensions means no output at all.

The operating rules travel with the code. [`docs/oliva/agent-guide.md`](docs/oliva/agent-guide.md) is the operating guide, imported by `AGENTS.md`, the open format that Claude Code, Codex, Cursor, Gemini CLI, Copilot, Aider, Zed and others read natively. A one-line `CLAUDE.md` stub imports it. `./oliva` is the single entry point, so docs never depend on script paths, and `./oliva doctor` is the read-only status check an agent runs before touching code. New to the project? [`docs/oliva/sanity-checks.md`](docs/oliva/sanity-checks.md) walks through every check and how they correlate, with a run-it-yourself checklist.

### 3. Staying patched is the default

Freshness and security run on separate clocks. The dependency cycle (`./oliva deps report` → `deps update`) comes due every ~45 days. A CVE doesn't wait for it: `./oliva deps audit` checks four layers, and `doctor` reminds you once a week has passed.

- **PHP packages:** `composer audit`.
- **JS packages:** `yarn audit`.
- **Inside the base images:** [Trivy](https://trivy.dev/) scans each base image's OS packages and binaries (where a libc or OpenSSL CVE lives), the layer the package audits can't see.
- **The compiled runtime:** PHP and the FrankenPHP server are built from source, so they're a package to no scanner. This layer reads the versions pinned in the backend `FROM` and compares them upstream: PHP against its release branch on php.net, FrankenPHP against its latest GitHub release.

There's one authoritative source per layer, never stacked. Trivy is version-pinned and run as a container, not through a floating action tag. Every app runs the same audit, so a CVE means one command per app instead of per-repo archaeology.

### 4. A contract, not a lock-in: bring your own backend

The backend is held to a written contract, [`docs/oliva/backend-contract.md`](docs/oliva/backend-contract.md): plain HTTP on `:80`, a `/health` that never touches the database, an `oliva-migrate` that is safe to run twice at once, an `oliva-seed` that cannot exist in the production image, a clean stop on `SIGTERM`. `./oliva conformance` tests any backend image against it **from outside**, image and HTTP only, the same way for the default and for yours. It also tests, through probes, that the backend trusts `X-Forwarded-For` only from the gateway and finishes a request in flight when a deploy stops it.

An app can be born with its own backend, in any language:

```bash
./oliva init "My App" --backend=custom
```

`backend/` starts with a one-stage Dockerfile to fill and a contract card, `backend/CONTRACT.md`, that the tools read. From then on `backend/` is yours (a sync never writes there), your image is tested before every deploy stops anything, and the checks that read PHP say `SKIP (backend=custom: outside Oliva's net)` instead of failing or lying. The price is stated plainly before you choose it: the backend's dependencies, tests and schema become yours. Oliva's own CI keeps this path honest with a control backend written in Python, born and tested on every run, and broken on purpose clause by clause in its negative controls.

### 5. Several apps on one small server

Everything Compose creates is derived from the project name (images, networks, volumes, network aliases), so apps never collide on the same Docker host. Staging is just one more app on the same host, with its own throwaway database and seeded data.

Going further, several apps can share one Postgres, RabbitMQ and reverse proxy instead of each running its own. That's the opt-in `shared` level (`./oliva compose-files shared`). Today it's built around the maintainer's own server layout (the shared services live in a separate infra repo) and isn't packaged for general use; making it a self-contained option is on the roadmap. The runbooks are in [`docs/oliva/agent-guide.md`](docs/oliva/agent-guide.md).

---

## Getting started

### Prerequisites

- [Docker](https://docs.docker.com/get-docker/) with Compose **v2.24+** (the overlays use the `!override` merge tag). Check with `docker compose version`.

### Start an app on Oliva

```bash
git clone -b release https://github.com/Markk-hyphen/oliva.git my-app
cd my-app
./oliva init "My App"                       # optional: --origin <url>, --demo, --backend=custom
docker compose up -d --wait                 # returns when every service is healthy
./oliva doctor
```

`release` is Oliva as an app receives it: the framework, without Oliva's own README, log and roadmap. `./oliva init` is the birth of the app. It asks for one thing, the name, and then: points the `oliva-upstream` remote at Oliva (that is how `oliva sync` finds it), writes the app's own `README.md`, `AGENTS.md`, `agent-commits.md` and `docs/concepts.md`, removes the live demo (`--demo` keeps it, with the realtime hub turned on), creates `.env` with every secret and the JWT key pair generated, and makes the first commit. From then on Oliva never writes to those files again, so they never conflict in a sync.

| Service | URL (dev) |
|---|---|
| App | http://localhost (the gateway publishes the only HTTP port; everything below rides it) |
| Backend | http://localhost/health answers `{"status":"ok"}`. Your routes go under `/api` |
| Mercure hub (`realtime` profile) | http://localhost/.well-known/mercure |
| RabbitMQ management (`queues` profile) | http://localhost:15672 |
| Database | localhost:5432 |

Hot reload is on: changes to `backend/src` and `frontend/src` show up without rebuilding (FrankenPHP's worker mode restarts on change, as in production). With `--demo`, the live canvas (`backend/src/Controller/LiveController.php` + `frontend/src/js/live.js`) shows Mercure working out of the box.

### Your first feature

```bash
docker compose exec backend bin/console make:entity        # asks for the fields, writes src/Entity/
docker compose exec backend bin/console make:migration     # diffs the schema into migrations/
docker compose up -d --wait                                # the migrate service applies it
docker compose exec backend oliva-test                     # PHPUnit, with the test database prepared
./oliva verify                                             # everything CI will check, before you push
```

A first integration test to copy is `backend/tests/Controller/HealthControllerTest.php`. Tests that boot the kernel use their own database (`<name>_test`); `oliva-test` creates and migrates it.

Two things worth knowing before they cost you an afternoon:

- **Only some backend paths are live-mounted** in dev: `src`, `tests`, `config`, `migrations`, `public`, `phpunit.dist.xml`. The build inputs (`composer.json`, `composer.lock`, `php-extensions.txt`) are baked into the image on purpose: after editing one, run `docker compose up -d --build backend`. `./oliva doctor` tells you when the image and those files disagree.
- **A failed migration stops the stack from coming up**, by design: `up --wait` says `service "migrate" didn't complete successfully`, and `docker compose logs migrate` (or `./oliva doctor`) shows the SQL error. Fix the migration and run `docker compose up -d --wait` again.

### Production

```bash
OLIVA_STACK=prod docker compose $(./oliva compose-files prod) build
OLIVA_STACK=prod docker compose $(./oliva compose-files prod) up -d --wait
```

`./oliva compose-files <stack>` prints a stack's compose arguments, from the one helper every Oliva tool uses: never write the list by hand.

The gateway publishes **http://localhost**; backend, database and RabbitMQ are internal and never reachable from outside. On a server, redeploys are `./oliva deploy`: pull, the guards, build, the image gate, and only then `down` and `up --wait`, so a failure before `down` leaves the running app serving. What can only fail after it (a migration, say) fails the deploy loudly, with the logs that say why. `./oliva deploy-staging` does the same for staging and seeds it.

Run `./oliva env check --prod` before the first `up`. In production the backend refuses to start on a secret that is missing, a placeholder or publicly known, and `./oliva deploy` checks the same before it stops the running stack. The fix is always `./oliva env init` on that machine.

---

## The default stack

These are the pieces Oliva makes robust, and the ones its guards, CI and update cycle know about.

| Layer | Technology |
|---|---|
| Backend | Symfony 7.4 (PHP 8.3) on FrankenPHP 1.14, worker mode in dev and prod · JWT auth (Lexik) |
| Gateway | Caddy: routing, Content-Security-Policy, trusted proxies; the only service that publishes a port |
| Frontend | Vite 6 · vanilla JS · Bootstrap 5, served by Caddy in production |
| Database | PostgreSQL + [pgvector](https://github.com/pgvector/pgvector) |
| Real-time | a standalone [Mercure](https://mercure.rocks/) hub, fed by a relay off the message bus |
| Queues | RabbitMQ + Symfony Messenger, with a worker that stops between messages on a deploy |
| Scheduled tasks | `supercronic` running `backend/scheduler/crontab` |
| Staging / seeding | [Foundry](https://symfony.com/bundles/ZenstruckFoundryBundle/current/index.html) + Doctrine Fixtures, behind `oliva-seed` in the `staging` image only (the production image cannot seed) |
| API testing | a [Bruno](https://www.usebruno.com/) collection in `api/`, per app (not shipped by Oliva: the requests are 100% domain) |
| Infrastructure | Docker Compose · multi-stage builds (`dev` / `prod` / `staging`) |

```
Browser
  │  HTTP
  ▼
Gateway (Caddy)
  │  /                       │  /api, /health   │  /.well-known/mercure
  ▼                          ▼                  ▼
Frontend (Caddy · Vite)   Backend (FrankenPHP · Symfony)   Realtime hub (Mercure)
                               │  SQL   │  AMQP        │  dispatch       ▲ publish
                               ▼        ▼              ▼                 │
                             PostgreSQL  RabbitMQ      realtime-relay ───┘
                              (+ pgvector)  └ worker / scheduler
```

The gateway owns routing, the Content-Security-Policy and trusted-proxy handling. Backend and frontend never face the client directly. In production behind the shared-infra edge proxy, the proxy terminates TLS and reaches the gateway over an internal network.

Realtime is a standalone Mercure hub. The default backend does not publish to it inline: it dispatches the update on the message bus, and `realtime-relay` delivers it, so a request never waits on the hub and nothing is lost if the hub restarts.

[`docs/oliva/concepts.md`](docs/oliva/concepts.md) explains the less obvious pieces (pgvector, AMQP, Mercure, the sync model). `docs/examples/` has reference skeletons of a queue producer/consumer and a Mercure publisher.

### Optional services (Compose profiles)

`backend`, `frontend`, `gateway` and `database` always come up. The rest is behind profiles, switched with `COMPOSE_PROFILES` in `.env` (empty = core only):

| Profile | Adds | You must also set |
|---|---|---|
| _(none)_ | `backend`, `frontend`, `gateway`, `database` | nothing: `./oliva env init` generated it all |
| `realtime` | `realtime` (the Mercure hub) | the Mercure keys (generated); `REALTIME_HISTORY_SIZE` (optional) |
| `realtime-relay` | `realtime-relay`, which delivers what the default backend dispatches to the hub | turn it on with `realtime`: `COMPOSE_PROFILES=realtime,realtime-relay` |
| `queues` | `rabbitmq`, `worker` | the RabbitMQ credentials (`env init` generates the password); `WORKER_CONSUME_ARGS` (optional, `.env.backend`) |
| `cron` | `scheduler` | nothing, but `backend/scheduler/crontab` must have jobs |

```bash
COMPOSE_PROFILES=queues,cron docker compose up -d
```

- **Forgetting a profile is caught:** the deploys abort before stopping anything when messages would go unconsumed, or when the app publishes realtime updates with no hub or no relay, and they warn about a crontab with jobs and no `cron`.
- **Removing a profile from `COMPOSE_PROFILES` doesn't stop a container that's already running.** Use `docker compose stop <service>` or `down`.
- **Adding a new optional service:** give it `profiles: ["<name>"]`, and never let a core service `depends_on` it, or Compose pulls it back up with the profile off. Then add a row above and a line in `.env.example`.

---

## Where it's heading

The through-line of Oliva is one move: **turn what is assumed into what is chosen.** Every role (gateway, frontend, backend, realtime, database, queue, worker, scheduler) is a slot, and every slot is meant to be the **default**, a **replacement** that honours its contract, or **absent**.

**Where it is today.** Every role has its own container. The database and the broker can live outside the app (a managed Postgres, a shared server). The backend has a written contract, a conformance suite, and a declared replacement: `--backend=custom`, tested on every deploy. Queues, realtime and the scheduler are opt-in profiles. Since 1.15.0 an app is born without the slots it does not need (`./oliva init "Name" --frontend=absent`, `--queue=absent`…) and moves queue, realtime, scheduler and frontend later with `./oliva slot`.

**Next: official backends and frontends.** Oliva is moving to three tiers per slot:

- **Default:** what Oliva stands behind with its whole net (today: Symfony on FrankenPHP, Vite).
- **Official:** Oliva-maintained alternatives, each with its slot's contract, its own automated security net (dependencies, CVEs, base images, end of life) and a control in CI, clearly labelled as such.
- **Custom:** anything that honours the contract, yours to maintain.

Coming as **official** kinds, in an order to be set by what users actually need: backends such as **FastAPI (Python)** and a **Node API**, and frontends such as **Next.js**. Their first versions will run without queues; queues for them will come later.

**And install-time scaffolding for those kinds:** `--backend=<kind>`, `--frontend=<kind>`, the next step after absent slots (planned for 1.16.0). Shared infra stays what it is, a property of the host, not a birth flag.

The reasoning, the slot contracts and the sequencing are in [`docs/roadmap.md`](docs/roadmap.md).

---

## Reference

### `./oliva`

| Command | What it does |
|---|---|
| `init "Name"` | the birth of an app (`--origin`, `--demo`, `--backend=custom`); `--adopt` for an app that already exists, and to carry it to a new compose layout after a sync |
| `doctor` | read-only status: branch, git, containers, migrations, resolved environment, bind mounts, deps/audit due, upgrade actions, sync status (in an app) |
| `env <init\|check> [--prod\|--staging]` | `init` creates or repairs `.env` (generates secrets and the JWT key pair, derives values, re-encrypts the key); with `--staging`, `.env.staging` and staging's own secrets and key pair. `check` verifies what Compose resolves for each service, the app's own included |
| `compose-files <stack>` | a stack's compose arguments (`dev`, `prod`, `shared`, `staging`), from the one helper; `--github-output` for CI |
| `deps <due\|report\|update\|audit\|scan-images>` | the maintenance cycle and the CVE audit |
| `sync <check\|start\|locks\|verify>` | pull Oliva into an app |
| `ack` | mark this machine's pending upgrade actions as done |
| `verify` | the full local check (`OLIVA_VERIFY_ONLY=<step>` runs one): environment, guards, the app's compose layer, bind mounts, the stack up, health and Mercure, migrations, schema, tests (`oliva-test`), the prod build and its image gate |
| `conformance [<image>]` | test a backend image against the backend contract, from outside (`--staging`, `--keep`, `--down`) |
| `release X.Y.Z` | cut an Oliva version (refuses without its `UPGRADING.md` section) |
| `deploy`, `deploy-staging`, `down`, `down-staging` | operate an app on a server |
| `version` | print `OLIVA_VERSION` |

### CI

`.github/workflows/ci.yml` runs on every push to `main` (and on demand), skipping docs-only changes. It reads the app's backend from `.oliva-app`: with `backend=custom` the PHP-only steps are skipped and a notice says which. Its jobs:

- **Env contract:** `./oliva env init`, then `env check` on the dev, prod and staging stacks. Red when a tracked file carries a real secret or overrides `.env`.
- **Tests:** build every image the stack builds (the app's layer included, files and targets from `./oliva compose-files`), bring up the stack, check the app's layer, check `/health` and Mercure, check migrations, validate the Doctrine schema, run the backend's tests (`oliva-test`).
- **Backend conformance:** the backend contract tested from outside on the `prod` and `staging` images, probes included.
- **Custom backend (the control):** in Oliva's own repository, an app born with `--backend=custom` and a Python backend, through conformance and `verify`.
- **The app's layer (the control):** in Oliva's own repository, an app born with a service of its own, built under the right tag, healthy, reachable, and its crash loops caught.
- **Compose 2.26.0 and the runner's:** the layer rules and the secret checks on both ends of the supported Compose range.
- **Prod config guard:** the production stack resolves as intended (`APP_ENV`, the worker, healthchecks).
- **Composer constraints guard**, **no pipe into head**, **Docker lint** (hadolint; the app's layer too, not blocking), **image scan** (Trivy, report-only; the layer's pulled images too).

An app can skip a step that legitimately doesn't apply to it, with `OLIVA_VERIFY_SKIP` locally or the `OLIVA_CI_SKIP` repo variable in CI. [`docs/oliva/qa-y-staging.md`](docs/oliva/qa-y-staging.md) covers what this verifies, the staging stack, and what Oliva deliberately does *not* check.

### Adding PHP extensions

`backend/php-extensions.txt` belongs to the app, one per line. Extensions bundled with PHP go without a version (the base image pins them). PECL extensions get an exact version:

```
bcmath
redis-6.2.0
```

### Environment variables

`./oliva env init` creates `.env` from `.env.example` and generates the secrets. Where things live:

| File | Tracked | Holds |
|---|---|---|
| `.env` | no | this machine's real values, secrets included |
| `.env.backend`, `.env.frontend` | yes | non-secret defaults. Never a secret: `.env.backend` loads after `.env` and would override it, publicly |
| `.env.example` | yes | every variable, with placeholders |
| `scripts/oliva/env.manifest`, `env.manifest` | yes | what each variable is (slot, kind, how its value is made). The second one is the app's: declare your own variables there |

Per service:

| Variable | Description |
|---|---|
| `COMPOSE_PROFILES` | optional services to bring up (see above) |
| `POSTGRES_USER` / `POSTGRES_PASSWORD` / `POSTGRES_DB` / `POSTGRES_VERSION` | local database |
| `DATABASE_URL` | the backend's connection, always in `.env`, a plain `postgresql://` URL. Standalone: derived from `POSTGRES_*` by `env init`. Shared infra or a managed database: the external URL (`env check` reports the slot as `REPLACED`) |
| `APP_ENV` / `APP_SECRET` | Symfony environment (`dev`; prod/staging are set by their overlays) and secret |
| `JWT_PASSPHRASE` | encrypts the JWT key pair, which `env init` generates in `secrets/jwt` |
| `SYMFONY_TRUSTED_HOSTS` | in production, your domain as a regex that also accepts `localhost` |
| `RABBITMQ_USER` / `RABBITMQ_PASSWORD` / `RABBITMQ_DSN` | broker credentials and Messenger DSN |
| `MERCURE_URL` / `MERCURE_PUBLIC_URL` | the hub, by name on the app network / as the browser sees it |
| `MERCURE_PUBLISHER_JWT_KEY` / `MERCURE_JWT_SECRET` | Mercure JWT keys |
| `GATEWAY_PORT` / `DB_PORT` | host ports in dev (defaults 80, 5432): set them for a second app on the same machine |

### Project structure

```
oliva/
├── oliva                   # the CLI: ./oliva <command>
├── OLIVA_VERSION
├── env.manifest            # the app's own variables (Oliva's are in scripts/oliva/env.manifest)
├── AGENTS.md / CLAUDE.md   # the repo's own agent notes; first line imports docs/oliva/agent-guide.md (+ one-line stub)
├── agent-commands.md       # chat commands for the agent
├── backend/                # Symfony app (FrankenPHP + Caddy)
│   ├── src/DataFixtures/   # Foundry fixtures, grouped by env
│   ├── php-extensions.txt  # the app's extra PHP extensions (Oliva ships it empty)
│   ├── scheduler/crontab   # consumed by supercronic
│   └── frankenphp/         # Caddy and PHP runtime config, oliva-migrate/seed/test/probe
├── frontend/               # Vite app (dev) / static build served by Caddy (prod)
├── gateway/                # Caddy edge: routing, CSP, trusted_proxies, /gateway-health
│   ├── Caddyfile           # Oliva-owned
│   └── app.d/              # the app's own route snippets (*.caddy)
├── realtime/               # Mercure hub (profile realtime): Caddyfile, key-guard entrypoint
├── docs/
│   ├── roadmap.md          # where Oliva is heading and why (Oliva's own: does not ship to apps)
│   ├── oliva/              # framework docs that ship to every app: agent guide, backend contract,
│   │                       #   glossary, sync system, UPGRADING, QA and staging, sanity checks
│   └── examples/           # reference skeletons (not live code)
├── scripts/
│   ├── oliva/              # deps, sync, verify, conformance, release, env, init templates
│   ├── lib/                # guards: env, queues, backend, bind mounts, image gate, upgrade
│   └── deploy*.sh / down*.sh
├── tests/                  # Oliva's own tests and the control backend (does not ship to apps)
├── compose.base.yml          # Oliva's: the gateway and the networks, every stack
├── compose.yaml              # Oliva's: dev, loaded by a bare `docker compose` (includes compose.state.yml)
├── compose.state.yml         # this app's dev list, rendered from .oliva-app
├── compose/<slot>/<level>.yml  # Oliva's: each slot by level (base, dev, prod, shared, staging)
├── compose/joints/<a>+<b>/   # Oliva's: what two present slots need from each other
├── compose.app.yml           # the app's own services, every stack (Oliva ships it empty)
├── compose.override.yml      # the app's, dev only (optional; Oliva has none)
└── secrets/                # the JWT key pair, made by ./oliva env init (gitignored)
```

---

## License

MIT
