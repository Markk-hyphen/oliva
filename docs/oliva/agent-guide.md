# Operating guide for apps built on Oliva

Framework base para construir webapps: backend Symfony (FrankenPHP), frontend Vite, base de datos PostgreSQL (con pgvector), tiempo real vía Mercure, colas vía RabbitMQ + Symfony Messenger, y un contenedor scheduler (cron) para tareas programadas. Todo orquestado con Docker Compose.

This file is the framework's operating guide for agents working on an app built on Oliva. It is part of the product: Oliva owns it, every sync updates it, and an app never edits it. What is specific to an app (what it is, its own rules) lives in the app's own `AGENTS.md`, whose first line imports this file.

## Versiones, actualizaciones y forks

Oliva se versiona (`OLIVA_VERSION`, tags `vX.Y.Z`) y las apps hechas con Oliva viven en **repos separados** (finanzas-ong, crypto-pulse) con un remote `oliva-upstream` que apunta acá. El sistema completo está en **`docs/oliva/actualizaciones.md`**; en corto:

- **Bajarlo a cada fork** (en el fork): `scripts/oliva/sync.sh check` en cada inicio de sesión; si está atrás → `sync.sh start` → resolver → `sync.sh locks` → commit → `sync.sh verify` → merge local a `main` → hacer lo que `./oliva doctor` lista en "acciones de upgrade" y reconocerlo con `./oliva ack` (por máquina: las `[host]` las muestra el `deploy.sh` de cada host hasta un `ack` ahí).
- **After a sync that changes the compose layout** (the one that brings 1.14.0): once the merge is committed, on
  the sync branch, before `sync.sh verify`, run **`./oliva init --adopt`**. Besides marking an app (its
  `.oliva-app`, since 1.7.0), it brings the checkout to the current compose layout: it reads the app's old
  pre-1.14.0 `docker-compose.override.yml` edits from git history, writes them to `compose.override.yml` (dev only),
  removes the old files, and proves every stack resolves what the app had, writing nothing if not. Idempotent
  ("nothing to adopt"). `sync.sh start` says so at its end, and the `compose-layout` guard (`verify`, `doctor`,
  both deploys) stops until it is done.
- **Propiedad de archivos:** `scripts/oliva/owned-paths.txt`. Un fork no edita los archivos de Oliva; si necesita otra cosa, se agrega a Oliva como opción y baja a todos.
- **Al cambiar algo que un fork tenga que acompañar** (renombre, variable nueva, paso manual), escribirlo en `docs/oliva/UPGRADING.md` en el mismo commit — es lo que `sync.sh` le muestra al fork. `release.sh` no publica sin esa sección, ni con acciones sin etiqueta `[lugar]` / `[lugar, guard: <id>]`. Antes de escribir una acción sin guard, preguntarse si se puede chequear: casi siempre es estado fuera de git (un `.env`, otro host), y un guard en `scripts/lib/upgrade-guards.sh` lo avisa en `verify`/`deploy` sin depender de que alguien lea la nota.

**Por qué importa:** antes de 1.1.0 nada avisaba que un fork había quedado atrás, y un fork con mes y medio de divergencia costó 19 conflictos (`add/add` del esqueleto Symfony, que hoy ya tiene ancestro común en todos los forks).

## Comandos principales

### Desarrollo
```bash
docker compose up
```
A bare `docker compose` is the dev stack: `compose.yaml` includes `compose.state.yml`, which lists `compose.base.yml`, the files of each slot this app has (`compose/<slot>/base.yml` and `dev.yml`: they mount the source code, FrankenPHP worker mode with a watcher, Vite with HMR, and publishes the gateway on `${GATEWAY_PORT:-80}`) and the app's `compose.app.yml`; Compose adds the app's `compose.override.yml` (dev only) when it exists. Which file is whose, and what an app may put in its own: "The app's compose layer" below.

**Migrations (since 1.11.0):** a one-shot `migrate` service applies them before any PHP service starts, and `docker compose up -d` runs it again, so a migration you just generated is applied by the next `up`. If it fails, nothing PHP starts, `up --wait` and the deploys fail with `service "migrate" didn't complete successfully`, and `docker compose logs migrate` (or `./oliva doctor`) shows the error. Two runs at once are safe (one wins, the other fails, nothing half-applied) as long as the migration is transactional; one that opts out (`isTransactional(): false`, `CREATE INDEX CONCURRENTLY`) is the app's responsibility.

**Dos apps a la vez en dev:** desde 1.9.0 el único puerto HTTP que publica el stack es el del `gateway` (default `:80`); backend y frontend viven en la red privada de la app. Los puertos del host (`:80`, `:5432`, y los de RabbitMQ) salen de variables con esos defaults. Una sola app no configura nada. Para levantar una segunda app Oliva en paralelo —que si no choca con *"port is already allocated"*— poné `GATEWAY_PORT`, `DB_PORT` (y, con el profile `queues`, `RABBITMQ_PORT`/`RABBITMQ_MANAGEMENT_PORT`) con otros valores en el `.env` de esa app. `BACKEND_PORT`/`FRONTEND_PORT` en un `.env` pre-1.9.0 quedaron sin uso; el guard `dev-ports` lo avisa.

**Usuario del host en dev:** los containers del backend corren como `${HOST_UID:-1000}:${HOST_GID:-1000}`, así lo que generan (la migración que creás con `migrations:diff`, el cache de `var/`) queda tuyo en el host y no root-owned (antes había que `sudo chown` para borrar el dir). Si tu `id -u` no es `1000`, poné `HOST_UID`/`HOST_GID` en tu `.env`; `./oliva doctor` lo chequea y avisa si no coinciden. Prod corre como root a propósito (no define `user:`). El frontend sigue como root (su `node_modules` es un volumen anónimo, no toca el host).

**Dev runs FrankenPHP worker mode (since 1.11.0), like production:** a watcher restarts the workers when a file under `src/`, `config/`, `.env` or `public/index.php` changes (`backend/frankenphp/worker.dev.Caddyfile`). Code shows up in well under a second. State kept between requests (a `static` property, a service that does not implement `ResetInterface`) now leaks in dev too, where you can see it, instead of first in staging. `verify` step `worker-mode` is red if dev falls back to classic (never set `FRANKENPHP_CONFIG` in `.env`). **Known Symfony limit:** it judges its compiled caches fresh by whole seconds, so a config file saved in the same second as a recompile, right after it, is not picked up (measured: about 30% of rapid code+config edits, the way an agent writes). `doctor` and `verify` (`dev-cache`) detect it to the nanosecond and print the fix: `docker compose exec backend rm -rf var/cache/dev && docker compose restart backend`. Since 1.12.1 a dev-only script (`backend/frankenphp/dev-cache-heal.php`) also drops such a cache once per worker start, which cuts the stale answers from about 60% to about 4% of rapid edits; the rest is still detected.

**JWT keys (since 1.11.0):** the pair lives in `./secrets/jwt` in every environment (gitignored), created by `./oliva env init`, owned by you, and mounted read-only into every PHP service. Nothing generates it at boot any more. `env init` moves a pre-1.11.0 dev pair out of `backend/config/jwt`, and gives back a `secrets/jwt` left root-owned by an older production stack; `env check` errors when the pair is missing or unreadable by the user the backend runs as.

**Archivos horneados que no se montan:** `phpunit.dist.xml` se bind-mountea, así que editarlo surte efecto sin rebuild. Los *inputs de build* (`composer.json`/`.lock`, `symfony.lock`, `php-extensions.txt`) NO se montan a propósito: cambiarlos pide `composer install` o recompilar extensiones, no copiar el archivo. `./oliva doctor` (paso "imagen vs fuente") compara sus hashes con la imagen y te dice "rebuildeá" si driftearon — así no corrés con una imagen vieja sin darte cuenta.

### Producción
```bash
OLIVA_STACK=prod docker compose $(./oliva compose-files prod) up -d
```
Usa imágenes compiladas (`<project>-backend:prod`, `<project>-frontend:prod`; ver "Nombres de imagen" abajo). El frontend queda expuesto en `:80`.

**A stack's files come from one place** (since 1.14.0): `./oliva compose-files <dev|prod|shared|staging>`
prints its arguments, built by `scripts/lib/compose-files.sh`, which every Oliva tool uses. Never write a
list of compose files by hand: the order matters (the base first, the app's layer last) and staging also
needs `--env-file .env --env-file .env.staging`. `OLIVA_STACK=prod` names the images the app's own
services build (`<project>-<service>:prod`); without it a production build tags them `:dev`, the dev
stack's name. On a host, `./scripts/deploy.sh` and `./scripts/deploy-staging.sh` do all of this.

### Build de producción
```bash
OLIVA_STACK=prod docker compose $(./oliva compose-files prod) build
```

## Estructura
- `backend/` — Symfony con FrankenPHP (Doctrine ORM/Migrations, pgvector, Mercure, Messenger)
- `frontend/` — Vite (Node), incluye demo de Mercure en vivo (`src/js/live.js`, sección "Live" de `index.html`)
- `docs/oliva/concepts.md` — glosario técnico del framework (pgvector, RabbitMQ, AMQP, modelo de sync, etc.). Solo lectura en una app; el glosario propio de la app es `docs/concepts.md`
- `docs/oliva/backend-contract.md` — the backend contract: what any backend (the default or a replacement) must do (image targets, `/health`, `oliva-migrate`, `oliva-seed`, signals), should do, and declares; the backend-tied slots and their valid combinations. Read it before changing the backend's lifecycle, health route or error responses. `./oliva conformance` tests this checkout's backend against it from outside (about a minute and a half; `--help`); a change to `/health`, `oliva-migrate`, `oliva-seed` or the stop behaviour is proven with it
- `docs/oliva/qa-y-staging.md` — qué garantías ofrece el framework (verify.sh, los jobs de CI, stack de staging, seeding) y qué NO cubre. Es el doc humano de lo que acá está desperdigado en runbooks
- `docs/oliva/` — docs **del framework** que bajan a cada fork: `actualizaciones.md` (sistema de updates) y `UPGRADING.md` (notas por versión)
- `scripts/oliva/` — herramientas de mantenimiento y sync (`deps.sh`, `sync.sh`, `verify.sh`, `release.sh`, `owned-paths.txt`)
- `OLIVA_VERSION` — versión del framework sobre la que está el checkout
- `compose.base.yml`, `compose.yaml`, `compose/<slot>/<level>.yml`, `compose/joints/<a>+<b>/<level>.yml` — Oliva's compose files, by slot and level since 1.15.0 (never edited in an app); `compose.state.yml` — this app's list, rendered from `.oliva-app` (never edited by hand); `compose.app.yml` (every stack) and `compose.override.yml` (dev only) — the app's. See "The app's compose layer"
- `.env.staging`, `secrets/jwt-staging/` — staging's own values and JWT key pair (gitignored, never production's), created by `./oliva env init --staging`
- `docs/examples/` — esqueletos de referencia (`*.php.example`) no registrados como código de la app
- `.env` — this machine's real values, **secrets included**. Gitignored. Created and repaired by `./oliva env init`
- `.env.backend`, `.env.frontend` — tracked, **non-secret** defaults. `.env.backend` loads after `.env` and overrides it
- `scripts/oliva/env.manifest` (Oliva's variables) and `env.manifest` (the app's, an extension point) — what each variable is: slot, kind, how its value is made. See "Environment contract" below

## Servicios incluidos y cómo desactivarlos

Además de `database`, `backend`, `frontend` y `gateway` (el edge Caddy que ruta `/api`, `/health` y `/.well-known/mercure` al backend, y lo demás al frontend; publica el único puerto HTTP del stack), `compose.base.yml` define:

| Servicio | Para qué | Si la app no lo necesita |
|---|---|---|
| `rabbitmq` | Broker para Symfony Messenger (colas `ingest`/`enrich` de ejemplo, comentadas) | Nothing: **opt-in** with the `queues` profile, like `worker`. Never remove its block: `compose.base.yml` is Oliva's, and the `compose-layout` guard stops `verify` and the deploys on an edited copy (since 1.14.0) |
| `scheduler` | Ejecuta `supercronic` con `backend/scheduler/crontab` para tareas periódicas. **Opt-in:** vive tras el profile `cron`, no arranca por defecto (mismo criterio que `rabbitmq`/`queues`). El crontab base viene vacío. | Por defecto ya no corre. Una app que necesite cron llena `backend/scheduler/crontab` y activa el profile con `COMPOSE_PROFILES=cron` en el `.env` (en prod, el `.env` **del host**: es lo que lee el `up` de `deploy.sh`). Si el crontab tiene tareas y el profile no está activo, `deploy.sh`/`deploy-staging.sh` lo avisan al final (`scripts/lib/cron-guard.sh`). Nothing to remove: without the profile it never starts (its block lives in Oliva's `compose.base.yml`, never edited in an app) |
| `worker` | Consumes Messenger messages (`oliva-consume`). **Opt-in** with the `queues` profile, together with `rabbitmq`, in every environment (dev, prod, staging, shared infra) since 1.8.0. See "The queue worker" below | Nothing: it only runs with `queues`. If the app routes messages asynchronously, `verify` and the deploys require it |
| `realtime` | Standalone Mercure hub (`dunglas/mercure`). **Opt-in** with the `realtime` profile since 1.10.0. See "The realtime hub" below | Nothing: it only runs with `realtime`. If the app publishes to Mercure, `verify` and the deploys require it |
| `realtime-relay` | Delivers dispatched Mercure updates to the hub (`oliva-relay`). Its own `realtime-relay` profile since 1.13.0; the default backend needs it together with `realtime` | Nothing: it only runs with `realtime-relay`. If the app publishes through the bus, the realtime guard requires it |

La base de datos usa la imagen `pgvector/pgvector:pg${POSTGRES_VERSION}` — es un Postgres normal con la extensión `vector` compilada y una migración que la habilita (`CREATE EXTENSION IF NOT EXISTS vector`). No tiene costo si la app no usa tipos `vector`; no hace falta quitarla.

### The queue worker

Since 1.8.0 `worker` is a service of `compose.base.yml` (`docker-compose.yml` before 1.14.0), behind `queues`, built from the
backend image; each overlay only sets its image and environment. Before, it existed only in
dev, and an app with queues in production enqueued messages that nothing consumed. Design and
reasons: `docs/roadmap/epics/E-queue-slot.md`.

- **Command:** `oliva-consume` (`backend/frankenphp/consume-messages.sh`) consumes every
  transport except the app's failure transport (its name is asked to Symfony) and recycles
  itself every hour or 128M; `restart:` brings it back. To change it, set
  `WORKER_CONSUME_ARGS` in `.env.backend` (the arguments after `messenger:consume`). Never
  consume the failure transport in the same loop: a poison message would be retried forever.
- **It never migrates.** It starts once `migrate` has exited 0 and the backend is healthy;
  the entrypoint skips its setup for any `messenger:consume`.
- **A consumer does not reload code:** after editing a handler, `docker compose restart worker`.
- **Stopping is graceful since 1.11.0** (`pcntl`): on SIGTERM (every deploy) the worker
  finishes the message in hand and exits. A handler longer than `WORKER_STOP_GRACE_PERIOD`
  (default `10s`, project `.env`) is killed and its message redelivered, so handlers must be
  idempotent: delivery is at least once. A signal also cuts a `sleep()`/`usleep()` short:
  never rely on one for correctness inside a handler.
- **One vhost per app and per environment on a shared broker.** Every app inherits the same
  queue names (`ingest`, `enrich`, `failed`): on the same vhost, a worker consumes another
  app's or environment's messages (measured: staging handled production's). See the shared
  infra and staging runbooks (`provision-rabbitmq.sh`).
- **Guarded** (`scripts/lib/queue-guard.sh`): messages routed to an asynchronous transport with
  no worker, a worker on the default vhost of an external broker, or staging on production's
  vhost → `deploy*.sh` abort before `down` (the running stack keeps serving), `verify` step
  `queue` is red, `doctor` shows it. A consumer that lives outside the stack on purpose is
  declared with `OLIVA_QUEUE_CONSUMER=external` in `.env`, and announced on every run.
- **JWT keys:** since 1.11.0 the worker, the scheduler and the relay mount `./secrets/jwt`
  read-only, like the backend: a handler that signs or reads tokens works there too.

### The realtime hub

Since 1.10.0 Mercure is its own `realtime` service (`realtime/`, the official `dunglas/mercure`
image with Oliva's Caddyfile), not a block inside the backend. **Opt-in** behind the `realtime`
profile, like `queues` and `cron`. Design and reasons: `docs/roadmap/epics/E-unbundle-roles.md`.
**Since 1.13.0 the relay has a profile of its own, `realtime-relay`**: the default backend
publishing through the bus needs `COMPOSE_PROFILES=realtime,realtime-relay`. `verify` and the
deploys stop on the hub without the relay ("REALTIME WITH NO RELAY") and on a relay without the
hub; a custom backend that posts straight to the hub needs the hub only.

- **Publishing is through the bus, never inline.** The backend dispatches a
  `Symfony\Component\Mercure\Update`; it lands on the `realtime` transport
  (Doctrine/PostgreSQL, `messenger.yaml`) and the `realtime-relay` (`oliva-relay`) POSTs it to
  the hub. So a request never waits on the hub; a hub down for a while delays events instead of
  losing them; an update dispatched inside a transaction exists only if the data committed. An
  app that needs an update sent inline injects `HubInterface` and calls `publish()` — the escape
  hatch. The `MessageBusInterface` path is the documented one and what the demo uses.
- **Latency:** the relay runs `--sleep=0.01` with the transport's `get_notify_timeout: 5000`;
  both are required (either alone is ~1 s; measured p95 ≈ 9 ms). Do not change one without the
  other.
- **The relay never migrates.** It waits for `migrate` (exited 0) and the backend healthy, then runs
  `messenger:setup-transports realtime` to create `messenger_messages` and consumes. A
  `schema_filter` in `doctrine.yaml` hides that table, so an app **without** the profile has a
  green `doctrine:schema:validate` and never creates it.
- **The hub holds only its key.** It gets `MERCURE_PUBLISHER_JWT_KEY` via `environment:` (not
  `env_file`), so no other secret reaches it; its entrypoint refuses an empty, placeholder or
  publicly known key in every environment. Admin API on localhost (it returns the key in clear).
  History: bolt, capped at `REALTIME_HISTORY_SIZE` (default 1000), no volume — kept across a
  restart, lost on a deploy.
- **`MERCURE_URL`** (`.env.backend`) points the backend/relay at the hub by name
  (`http://realtime/.well-known/mercure`). Leaving it at `localhost`/`backend` makes the backend
  publish to itself: `env check` errors, `verify` is red, `deploy*.sh` abort before `down`.
- **Guarded** (`scripts/lib/queue-guard.sh`, `realtime_guard`): the app uses Mercure (code
  references `Symfony\Component\Mercure`) but the stack has no `realtime` service → the gateway
  answers 502 and updates pile up, so `verify` step `queue` is red and `deploy*.sh` abort. The
  `queues` worker (`oliva-consume`) excludes the realtime transports: they are the relay's.
- **One hub and one relay per app and per environment** on a shared setup, same as the worker
  (the relay reads the app's own database; nothing is shared). `./oliva init --demo` turns on the
  `realtime` and `realtime-relay` profiles, since the live canvas publishes through Mercure.

### Born without a slot (since 1.15.0)

`./oliva init "My App" --<slot>=<state>` (or `--<slot> <state>`), once per slot: `backend`, `frontend`, `database`,
`queue`, `realtime`, `scheduler` (the gateway is never left out). The states are `default` and `absent`; the backend
also takes `custom` (see "Your own backend" below).

- **`--<slot>=absent`** leaves the slot out. Its files are not in the first commit (`scripts/oliva/slot-absent-paths.txt`
  lists them; `backend/scheduler/` stays with the scheduler absent, since the backend image copies its crontab), its
  line is in `.oliva-app`, its services are never defined, and its variables are never generated. The README names
  only what the app has. A frontend-only app: `--backend=absent --database=absent --queue=absent --realtime=absent
  --scheduler=absent`. An API with no frontend: `--frontend=absent`.
- **The combination is checked before anything is written.** A refusal leaves the clone as it was (no commit, no
  `.env`) and names the flag to change: no backend with a database, queue, hub or scheduler present; backend and
  frontend both absent; a database absent under a backend that needs one. `--demo` needs the default backend, the
  default frontend and the hub.
- **`--queue=default`, `--realtime=default`, `--scheduler=default`** ask for an opt-in slot: its profile is turned on
  in `.env` (`queues`; `realtime`, plus `realtime-relay` under the default backend; `cron`). Without the flag the slot
  is present and off, as before 1.15.0.
- **Every sync keeps it so:** an absent slot's files never come back with a merge, even when Oliva changed them
  (`sync.sh start` lists what it left out); `sync.sh locks` skips yarn with the frontend absent, composer with the
  backend absent.
- After birth, a slot changes with `./oliva slot <slot> <state>`, never by editing `.oliva-app` (next section).

### Slots after birth: `./oliva slot` (since 1.15.0)

`./oliva slot` lists every slot, its state, one line of what it means, whether its profile is on in `.env`, and the
state it can move to. `./oliva slot <slot> <default|absent>` moves **queue, realtime, scheduler and frontend**. The
backend and the database are chosen at birth (another backend is other code owning the data; Oliva never creates or
drops a database under a running app), and the gateway is always there: those are refused, with the reason.

- **A move prints what it will do and asks.** With no terminal (an agent, a script) it needs `--yes`: without it, it
  prints the plan and changes nothing. It needs a clean tree (untracked files included), and is **one commit of its
  own** (`slot: queue absent`).
- **It reads the tag of the app's Oliva version** (`vX.Y.Z` of `OLIVA_VERSION`), never the tree nor `release`'s tip.
  The sync does not fetch tags: without it, the command refuses and prints `git fetch oliva-upstream tag vX.Y.Z
  --no-tags`.
- **absent → default** gives exactly what a birth with the slot gives at that version: the same files (from the tag;
  the starter pages rendered with the app's name when it was born without the demo; a custom backend's
  `compose/backend/dev.<slot>.yml` from its template), no marker line, `compose.state.yml` rendered, then `env init`
  (staging too, where `.env.staging` exists) and the slot's profile turned on in `.env`. The next sync brings Oliva's
  changes to the slot again.
- **default → absent** refuses on evidence that the app uses the slot, naming it: a file of the slot the app edited
  or added (compared with what a birth gives), a custom card answering `yes` or `pending`, or the check `verify` and
  the deploys run on the stack as it would be (a message routed asynchronously, Mercure in `backend/src`, a task in
  the crontab). Otherwise it removes the slot's files, writes `<slot>=absent`, takes its profile out of `.env`,
  **stops and removes the slot's containers** in this project, and **keeps its volumes**, naming each with the
  command that deletes it. Ignored files left on disk (`frontend/node_modules`) are named, not deleted.
- **Every move is judged by the checks verify runs first** (the slot combination, the compose layout) and undone
  whole when the move turned it red: nothing half-done stays. What was red before it (a second slot the backend does
  not use) is said, and left for its own move. A custom backend whose card answers `no` for a present queue or
  scheduler is red until `./oliva slot <slot> absent`: the move is the fix.
- **`README.md` is the app's:** a move never edits it (a born app's table lists the hub; the output says so).
- **Other machines:** a move is a commit. On each host, after `git pull`: `./oliva env init` and the profile in that
  host's `.env` (the command prints which), then its deploy, which removes containers no stack defines. In a dev
  checkout that pulled a move, `./oliva doctor` names such containers (`orphan containers`) with the fix.

### The gateway follows the slots (since 1.15.0)

Each of the gateway's three routes belongs to a slot, and its state picks the route's snippet:
`gateway/slots/<slot>.<state><external>.caddy` (Oliva's files, baked into the image, bind-mounted in dev).

- **Present** while the slot's compose files are loaded: `compose/<slot>/base.yml` sets
  `OLIVA_GATEWAY_<SLOT>=present` on the gateway, and nothing else does. **Absent** (unset): the route answers
  404, as JSON for `/api*`, `/health` and `/.well-known/mercure` (`{"error":"no backend in this app",…}`),
  even if a stray container of the slot still runs.
- **`-external`** while the slot's knob below is set (`STAGING_` in staging): the route goes there, present or
  absent. An absent backend with `GATEWAY_BACKEND_UPSTREAM` set is a frontend-only app talking to an API elsewhere.
- **Never set a state by hand.** The layer guard refuses `OLIVA_GATEWAY_*` in `compose.app.yml` and in the app's
  `env.manifest`. A typo or an empty value makes the gateway refuse to start, naming the file
  (`File to import not found: /etc/caddy/slots/backend.presnt.caddy`), never a silent "absent".
- `/gateway-health` answers 200 in every state. The realtime slot present with its `realtime` profile off still
  answers 502 (no upstream), as before; the realtime guard covers that case.

### Checks on an absent slot (since 1.15.0)

A check that needs a slot's services says `SKIP (<slot> absent)` when the slot is absent, never silent and never
red: `verify` (health, migrations, tests, gate and the default backend's steps with the backend absent; mercure
with realtime absent), `doctor` (one `SKIP (backend absent)` line per backend check), both deploys (the image gate;
staging's seeding). The gateway step checks what an absent route answers: `/health` the gateway's 404 JSON without a
backend, `/` its 404 without a frontend (unless a knob sends the route elsewhere: then said, not judged).

Red, naming the fix `./oliva slot <slot> default`: Mercure used in `backend/src` with realtime absent, a message
routed asynchronously with the queue absent, a task in `backend/scheduler/crontab` with the scheduler absent (the
file stays: the backend image copies it).

`scripts/oliva/deps.sh` (`report`, `audit`, `update`, `scan-images`) does the same: an absent slot's base images,
runtime EOL and packages are not scanned nor reported, and one line says which (`SKIP  absent: queue realtime`). A
present slot whose Dockerfile is missing is red, naming the file: the scan never passes on a shorter list.
supercronic is still reported with the scheduler absent, since the default backend's image carries it.

### Pointing the gateway elsewhere (since 1.13.0)

The gateway routes `/api` and `/health` to the backend, `/.well-known/mercure` to the hub and the
rest to the frontend. Each route is a knob in `.env`; unset or empty is Oliva's own service:

| Knob (staging reads `STAGING_` + the same name) | Default |
|---|---|
| `GATEWAY_BACKEND_UPSTREAM` | `backend:80` |
| `GATEWAY_REALTIME_UPSTREAM` | `realtime:80` |
| `GATEWAY_FRONTEND_UPSTREAM` | `frontend:3000` in dev (Vite), `frontend:80` elsewhere |

- **A value is what Caddy takes:** `host:port`, `https://host` (TLS), an IP, or several separated
  by spaces (load-balanced). Setting one replaces that slot: `env check` reports it `REPLACED`.
- **In production a knob can only point out of the stack** (an external host, an IP, or on shared
  infra another project's alias on `proxy_net`): the deploys run Oliva's compose files only, so a
  service of the app's own cannot run inside the production stack (friction X27). In dev, a service
  added in `compose.override.yml` (dev only) can be pointed at by name.
- **Staging never inherits production's knobs.** It reads `STAGING_GATEWAY_*`, unset = Oliva's
  services: a production backend outside the stack is production's data, and staging must not
  reach it by default. To mirror production on purpose, give the staging knob the same value;
  `env check` announces both cases on every staging deploy.
- **The upstream receives the client's `Host` header**, not its own name. A service that routes by
  `Host` (most shared hostings and platforms) answers 404 or a wrong site behind the gateway. There
  is no per-slot switch yet.
- **`env check` stops a deploy before `down`** on an upstream that goes nowhere: a name that is not
  a service of a standalone stack, or `frontend:3000` (Vite's dev port) outside dev. On shared infra
  a name that is not a service may be another project's alias: it is warned about, not checked. It
  warns when a knob in `.env` loses to a compose file or to an exported shell variable.
- **A Mercure hub outside the stack:** point the realtime knob at it, set `MERCURE_URL` in
  `.env.backend` to its publish URL (`.env.staging` for staging), and keep the `realtime-relay`
  profile without `realtime`: the relay publishes there, and subscribers reach it through the
  gateway. The realtime guards announce it on every run; `env check` errors while `MERCURE_URL`
  still points at Oliva's hub.
- **A backend outside the stack** while Oliva's default backend still runs is the hybrid of
  `docs/oliva/backend-contract.md` ("What Oliva does not see"): announced on every run.

Before 1.13.0 these knobs never reached the gateway: a line in `.env` was ignored with no error.

### Your own backend, and what 1.13.0 changed for every backend

An app can be born with its own backend: `./oliva init "My App" --backend=custom`. Read
"Your own backend" in `docs/oliva/backend-contract.md` before choosing it: the price is stated
there. In short, `backend/` becomes the app's (a sync never writes there), its contract card
`backend/CONTRACT.md` is read by the tools, its image is tested from outside on every deploy,
and the checks that read PHP say `SKIP (backend=custom: outside Oliva's net)`.

For every app, default backend included:

- **The image gate** (`scripts/lib/image-gate.sh`): the deploys, after `build` and before
  `down`, and `verify` (step `gate`) test the backend image about to run: every service's
  command present, no seed or probe in prod, `/health` answering with no database, the image's
  `HEALTHCHECK` declared and passing, `SIGTERM` honoured. A failure stops the deploy with the old
  stack still serving, and names the cause.
- **Bind mounts never create their source.** Oliva's compose files use the long syntax with
  `create_host_path: false`: a missing source makes `up` fail instead of Docker creating a
  root-owned directory that hides the image's files. `bind_guard` (`doctor`, `verify` step
  `mounts`, the deploys) reports missing sources and directories Docker already made. A mount
  of the app's own in the short syntax still works; it is checked the same way.
- **`verify` step `tests`** runs `oliva-test` in the dev backend (the default's prepares the test
  database and runs PHPUnit; it replaces `scripts/lib/test-db.sh`). `OLIVA_VERIFY_SKIP=phpunit`
  still skips it. `health` and `mercure` are checked from the gateway container, on the port
  this stack's gateway really publishes.
- **The conformance verdict** is kept in `.oliva/conformance-state`, tied to the image ID; the
  suite now also tests trusted proxies (D1) and draining (D2) through probes the default's
  staging and dev images carry (`oliva-probe`, `/_oliva/slow`, never in prod).

### The backend's image and its contract (since 1.12.0)

What any backend must keep doing is `docs/oliva/backend-contract.md`; `./oliva conformance`
tests it from outside (CI job `conformance`). For the default backend, what changed in 1.12.0:

- **Build targets are `dev`, `prod`, `staging`** (were `frankenphp_dev`/`_prod`/`_staging`).
  A service of the app's own that builds `backend/Dockerfile` names one of them.
- **The `oliva` build context.** The backend and realtime builds copy Oliva's list of publicly
  known secrets from `scripts/oliva/` through a named context. `compose.base.yml` passes it
  (`x-backend-build`); a service of the app's own that builds `backend/Dockerfile` adds
  `additional_contexts: { oliva: ./scripts/oliva }`. Without it BuildKit answers a misleading
  "pull access denied, repository does not exist". `verify` (step `backend`) and the deploys,
  before `down`, stop on a missing context or a target the Dockerfile does not have.
- **`oliva-seed`** in the `dev` and `staging` images only: `doctrine:fixtures:load` with the
  environment's group (`OLIVA_SEED_GROUP` picks another). It replaces the data. Dev:
  `docker compose exec backend oliva-seed`.
- **`SYMFONY_TRUSTED_HOSTS`** (`.env`, empty by default = any `Host` accepted). Production
  should set it to the app's domain as a regex, **keeping `localhost`** (the healthcheck calls
  it): `'^(localhost|example\.org)$'`. `env check` warns in production while it is empty, and
  errors (deploys stop) on a value that refuses `localhost`.
- **The gateway's proxy trust follows the topology:** a standalone production stack trusts no
  proxy (`127.0.0.1/32`), shared infra trusts the private ranges (the edge proxy). A real proxy
  in front of a standalone stack: set `GATEWAY_TRUSTED_PROXIES` in the host's `.env`
  (`env check` warns that it was widened). Reasons: `docs/oliva/concepts.md`, trusted proxies.
- **The gateway answers its own 502/503/504 as JSON** on `/api*` and `/health`
  (`{"error":"backend unavailable","status":502}`); a 5xx from the backend passes untouched.
  The default backend's own errors are still HTML (no serializer): the contract recommends JSON.
- **A plain `DATABASE_URL`** (`postgresql://user:pass@host:5432/db`, no `?serverVersion=…`):
  `env init` writes it for a new `.env`; an existing one keeps working. The server version and
  the charset live in `doctrine.yaml`.
- **`oliva-migrate` fails fast** on errors waiting cannot fix (wrong password, unknown database
  or role) and prints the driver's error as its last line.

### Aislamiento por app: todo cuelga del project name

Varias apps Oliva conviven en el mismo host (en dev, tu máquina; en prod, el VPS). Todo lo que Compose crea se deriva del **project name** (nombre del directorio, `-p <app>` o `COMPOSE_PROJECT_NAME`), y nada se nombra fijo:

| Recurso | Nombre | Ejemplo (`-p ong`) |
|---|---|---|
| Imágenes | `<project>-<servicio>:<entorno>` (`dev`/`prod`/`staging`) | `ong-backend:prod`, `ong-staging-frontend:staging` |
| Red privada | `<project>_app_network` | `ong_app_network` |
| Volúmenes | `<project>_<volumen>` | `ong_db_data` |
| Alias en `proxy_net` | `<project>-frontend` | `ong-frontend` |

**Regla para forks:** no introducir nombres globales (`image:` con tag fijo, `name:` en redes/volúmenes, `container_name:`). Un nombre fijo es global al daemon Docker y choca en silencio con la otra app: hasta Oliva 1.1 el tag `app-backend-dev:1.0` hacía que el build de finanzas-ong pisara la imagen de CMP (y viceversa), y la red `app_network` era la misma para las dos.

**Guard de colisión en los scripts** (`scripts/lib/project-guard.sh`, sourceado por `deploy*.sh`/`down*.sh`): antes de `down`/`up`, aborta si el project ya tiene containers levantados desde **otro** directorio (label `com.docker.compose.project.working_dir`, que Compose pone solo), y rechaza nombres de app que terminen en `-staging` (sufijo reservado). Lo que el guard **no** cubre: `infra/scripts/provision-postgres.sh` se sigue tipeando a mano y puede driftear del project name. Convención: `<app>_db`/`<app>_user` con el mismo `<app>` que el `-p`.

**Profiles en el `down` de los scripts:** `deploy*.sh`/`down*.sh` bajan con `--profile '*'`. Un `down` sin profile activo deja corriendo, sin error, a los servicios con `profiles:` que un overlay redefine (`scheduler`/`rabbitmq` en `prod.yml`): el stack viejo sobrevive al deploy. El `COMPOSE_PROFILES=cron` de antes reemplazaba los profiles del `.env` y dejaba afuera a `queues`. `'*'` también mete en scope a `database`/`rabbitmq` desactivados en shared-infra; no tienen containers en ese project, así que el `down` no hace nada con ellos.

### Constraints de composer: siempre con techo, pisos con `bump-after-update`

Todo constraint de `require`/`require-dev` en `backend/composer.json` lleva techo (`^x.y`,
`x.y.*`). Uno sin techo (`*`, `>=x`, `dev-main`) deja que `composer update` instale un major
sin aviso: así entró mercure-bundle 0.6 y rompió el build. Lo frena
`scripts/oliva/unbound-constraints.php`, que corre antes de `deps.sh update`, antes de
`sync.sh locks` y en el CI (job `composer-constraints`). `composer validate` hace lo mismo
pero solo sobre `require`.

`"bump-after-update": true` **se queda a propósito**: sube el piso de cada constraint a la
versión instalada (`^3.6` → `^3.7.5`) y nunca toca el techo. Ese piso es lo que impide que
composer **baje** una versión sin avisar cuando un fork agrega una dep que la restringe
(`composer require -W`) o en `sync.sh locks`: sin piso, el fork se queda en una versión que
Oliva ya no testea y el comando termina OK. El costo es ~6 líneas de diff por ciclo de deps en
un archivo SHARED.

Lo que los techos no cubren: una dep **transitiva** puede saltar de major si la directa declara
compatibilidad (`doctrine/orm` acepta `dbal ^3 || ^4`). `deps.sh update` las marca con
`⇑ MAJOR` en el resumen: mirar el changelog antes de mergear.

### Deuda conocida: environments de Bruno commiteados se ensucian solos al testear

La convención de API testing con Bruno (ver `README.md` de la collection `api/` de cada fork, heredada de este patrón) commitea `environments/{staging,prod}.bru` con valores de ejemplo (`project_id`, `member_id`, `batch_id`, montos de los requests). Bruno **escribe de vuelta al archivo en disco** cada vez que el usuario edita una variable desde la UI (el ícono del ojo) o cuando un script `post-response` hace `bru.setVar(...)`. Como esos `.bru` están trackeados en git, **cada sesión de testeo real dirty-ea archivos commiteados** con valores efímeros de esa sesión (ids de fixtures, montos de prueba) — encontrado al testear finanzas-ong (Marcos: `project_id: 1→29`, `member_id: 1→76`, montos `150.00→15000.00`).

Hoy la única mitigación es manual: `git checkout -- api/` después de cada sesión, antes de commitear cualquier otra cosa — funciona pero depende de acordarse.

**Fix sugerido (no implementado), evaluado con Marcos en finanzas-ong:** clonar los environments a una copia personal gitignoreada (`environments/staging.local.bru`, `environments/prod.local.bru`) y trabajar siempre sobre esa en Bruno — los archivos commiteados quedan de plantilla limpia para siempre, nunca los toca la UI. Mismo patrón que `.env.example` → `.env` (gitignoreado) ya usado para los secrets de prod en esta misma collection. Implementar en Oliva (`api/README.md` + `.gitignore` + generar los `.local.bru` iniciales a partir de los committeados) para que baje ya resuelto a cada fork, en vez de backportearlo desde un fork puntual.

## The app's compose layer (since 1.14.0)

An app adds services of its own (a PDF renderer, a mail catcher, an OCR worker) and a few settings to Oliva's
services without editing a file of Oliva's. Design and reasons: `docs/roadmap/epics/E-backend-slot.md`, phase D
(OD1–OD11); what a person reads is this section.

### Which file is whose

| File | Whose | Loaded |
|---|---|---|
| `compose.base.yml` (the gateway, the networks) | Oliva | every stack, first |
| `compose/<slot>/<level>.yml` (level: `base`, `dev`, `prod`, `shared`, `staging`) | Oliva (with `backend=custom`, `compose/backend/dev.yml`, `dev.queue.yml`, `dev.scheduler.yml` are the app's) | the stacks of that level, while the slot is present |
| `compose/joints/<a>+<b>/<level>.yml` | Oliva | while both slots are present (what one needs from the other) |
| `compose.yaml` | Oliva | dev: a bare `docker compose` (it includes `compose.state.yml`) |
| `compose.state.yml` | rendered from the app's `.oliva-app` (birth, `init --adopt`, the sync) | dev: the list `compose.yaml` includes; never edited by hand |
| **`compose.app.yml`** | **the app** | **every stack** (dev, production, shared infra, staging), last |
| **`compose.override.yml`** | **the app** | **dev only** (Compose finds it; every Oliva tool names it) |

Oliva's files are never edited in an app: a sync would overwrite the edit, or carry it silently. The
`compose-layout` guard compares them with Oliva's version (`scripts/oliva/compose-layout.sha256`) and stops
`verify`, `doctor` and both deploys while one differs, a pre-1.14.0 `docker-compose*.yml` is left,
`compose.state.yml` differs from what `.oliva-app` says, or a file of a slot the app left out is still there.
The production, shared and staging lists are built the same way, from the marker (`./oliva compose-files
<stack>`). An app crossing from an older Oliva gets there with `./oliva init --adopt` (the sync flow above);
from 1.14.2 the 1.15.0 sync does it by itself.

### What goes in `compose.app.yml`

- **A service of the app's own**, on `app_network` (Oliva's services reach it by its name, `http://pdf:3000`).
- **On Oliva's services, additions only:** a variable of the app's own (declared in `env.manifest`), a new
  volume target, `depends_on`, labels. Nothing else: a layer adds, it never removes or replaces. A variable in
  `.env` already reaches Oliva's services (their `env_file`); `environment:` there is only for a value `.env`
  does not hold.
- To reach an app service **from outside**: a route in `gateway/app.d/<name>.caddy` (the app's directory), never
  a published port or a shared network.

Refused (the deploys stop before `down`, `verify` step `layer` is red, `doctor` says it). Each message names the
fix:

| Refused | Why |
|---|---|
| `env_file:` on a service of the layer | it receives a whole file: every Oliva secret, and production's values in staging. Pass each variable: `environment: { NAME: "${NAME}" }` |
| `!reset`, `!override`; removing a service, a variable, a mount or an entry of Oliva's | the layer only adds |
| changing `image:`, `build:`, `command:`, `networks:` or any other key of Oliva's service | that replaces the slot; a slot is replaced by declaring it (`backend=custom`) |
| setting one of Oliva's variables (`APP_ENV`, `DATABASE_URL`…) or one the app's `env.manifest` does not declare | Oliva's go in `.env`, where `env check` sees them; the app's own are declared first |
| `container_name:`, `name:` on a network or volume, `external:` | global to the Docker daemon: they collide with the next app, and with this app's staging |
| `network_mode:`, a service off `app_network`, a service on `proxy_net`/`data_net` | off the app's network nothing reaches it; on a shared one its name answers for every app (X35) |
| a service named `postgres` or `rabbitmq` | infra's names on `data_net` (layer-data.txt `reserved`) |
| a key on, a `depends_on` on, or a service named like one of Oliva's services this app's stack does not have (its slot absent: `backend:` with the backend absent, `worker:` with the queue absent) | Compose would answer "has neither an image nor a build context"; a whole service of that name would replace the slot through the layer, with no declaration, card or image gate. The message names the absent slot and how to bring it back (since 1.15.0) |
| a building service without exactly `image: ${COMPOSE_PROJECT_NAME}-<service>:${OLIVA_STACK:-dev}` | without it dev and production builds share one tag; any other name is host-wide |
| a restart policy with no healthcheck (compose's or the image's) | a crash loop passes `up --wait` as healthy |
| a writable bind of the checkout, in staging (announced in production) | production and staging on one host would write the same directory (`:ro`, or a named volume) |

Announced, not refused: a service with no restart policy and no healthcheck (a later crash leaves it down,
unseen), a published host port, a writable bind of the checkout in production (a staging deploy refuses it).

**`compose.override.yml` (dev only)** relaxes what only matters in production: `env_file:`, `!reset`/`!override`, a
restart policy without a healthcheck, a service off `app_network` are announced, not refused. Isolation
(`container_name:`, `external:`, shared networks) and the exact `image:` of a building service are refused there
too. A dev-only service receiving one of Oliva's secrets is announced.

### Images

A service that builds names its image exactly `${COMPOSE_PROJECT_NAME}-<service>:${OLIVA_STACK:-dev}`. Oliva's
tools set `OLIVA_STACK` per stack (`dev`, `prod`, `staging`; inside each command, never exported): a command
typed by hand for production needs it, `OLIVA_STACK=prod docker compose $(./oliva compose-files prod) build`.
An image pulled from a registry is pinned to a version tag (`gotenberg/gotenberg:8`): `./oliva deps audit` (and
CI's image scan) scans the layer's images, and announces one with no tag or `:latest`.

### Environment and secrets

- Declare each variable of the app's own in `env.manifest`; its SLOT may be the service that reads it
  (`PDF_API_KEY pdf secret gen:hex32`): `env check` then reads it on that service.
- **Oliva's secrets never reach an app service unseen.** `env check` refuses a value of an app service (and of
  `frontend`, `gateway`, the hub) that equals one of Oliva's secrets, or contains one of 16 characters or more,
  under any name and anywhere in the service (environment, command, labels, healthcheck, build args), and a bind
  of `./secrets`. A service that really needs one declares it with a `share` row (`MERCURE_JWT_SECRET ws-bridge
  share -`, `secrets/jwt ws-bridge share -`): announced on every run, with what else that value gives (a shared
  `DATABASE_URL` also gives the database password).
- **Staging**: `.env.staging` sets every variable of the app's `env.manifest` and every `${VAR}` `compose.app.yml`
  interpolates, even to production's value (then it is a decision). `env init` generates staging's own `gen:`
  secrets; `env check --staging` names what is missing.

### Where it is checked

The same rules (`scripts/lib/layer-guard.sh`) run in both deploys after the build and the pull, before `down`
(the old stack keeps serving), in `verify` (step `layer`, dev and prod; `OLIVA_VERIFY_ONLY=layer ./oliva verify`
runs it alone), in `doctor` (one line), and in CI: the `tests` job builds every image the layer builds and runs
the layer step after `up --wait` (`layer: pdf healthy`); hadolint reads the layer's Dockerfiles without blocking.
After `up --wait`, the deploys print the same status line.

**The app's own tests of its services** are the app's, in a workflow of its own (Oliva's `ci.yml` is replaced on
every sync). A starting point, `.github/workflows/<app>.yml`:

```yaml
name: App
on: { push: { branches: [main] }, workflow_dispatch: ~ }
jobs:
  services:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: ./oliva env init
      - run: HOST_UID=$(id -u) HOST_GID=$(id -g) docker compose up -d --wait --build
      - name: The backend renders a PDF through the app's service
        run: docker compose exec -T backend bin/console app:pdf:smoke   # your own check
      - if: failure()
        run: docker compose logs --tail 80
```

### Example: a PDF renderer

The backend renders PDFs through Gotenberg, a service of the app's own. `compose.app.yml`:

```yaml
services:
  pdf:
    image: gotenberg/gotenberg:8          # pulled: a version tag, not :latest
    restart: unless-stopped
    networks: [app_network]
    healthcheck:                          # the image declares none; a restart policy needs one
      test: ["CMD", "curl", "-fsS", "http://localhost:3000/health"]
      interval: 5s
      retries: 12
  backend:
    depends_on:
      pdf: { condition: service_healthy }
```

The backend learns where the renderer is from a variable of the app's own: `env.manifest`: `PDF_URL backend plain
-`; `.env.example` and `.env`: `PDF_URL=http://pdf:3000`; `.env.staging`: the same line (staging sets it too). No
`environment:` on `backend` for it: Oliva's services already load `.env` (and `.env.staging` in staging) through
their `env_file`. `environment:` in the layer is for the app's own services, which take no `env_file`
(`environment: { PDF_API_KEY: "${PDF_API_KEY}" }`). `verify` then shows `+ pdf  gotenberg/gotenberg:8  networks:
app_network  healthcheck` and `~ backend  depends_on: pdf`; after `up`, `layer: pdf healthy`. The backend calls
`http://pdf:3000/forms/chromium/convert/html` (proven: a real PDF back). If the image was built here instead (`build: ./pdf`), it
would add `image: ${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK:-dev}`.

## Infra compartida (opcional): the `shared` level (`compose/<slot>/shared.yml`)

Overlay genérico, **opt-in**, para cuando varias apps Oliva comparten un mismo
VPS con Postgres/RabbitMQ/reverse-proxy en un repo de infra separado (no es
código de Oliva ni de ninguna app — es su propia capa de Infrastructure-as-Code,
ver convención en `agent-commands.md`/memoria del proyecto de infra).

Since 1.15.0 shared infra is a level: each present slot's `shared.yml` (and the gateway's, `compose/gateway/shared.yml`) stacks on top of its `prod.yml`, never replacing it (`./oliva compose-files shared` is the whole list):

```bash
# Standalone (DB propia, de siempre):
OLIVA_STACK=prod docker compose $(./oliva compose-files prod) up -d

# Con infra compartida (project name ÚNICO con -p, sin DB/Rabbit locales):
OLIVA_STACK=prod docker compose -p ong $(./oliva compose-files shared) up -d
# (sin listar servicios: el profile inerte excluye database/rabbitmq y el
#  profile `cron` excluye scheduler. Si la app necesita cron, declarar
#  COMPOSE_PROFILES=cron en el .env y llenar backend/scheduler/crontab.)
```

Qué hace (Docker Compose ≥ 2.26.0, the minimum Oliva supports since 1.14.0; `verify` and the deploys check it):
- Anula `depends_on: database` de `backend`/`scheduler` con `!override {}` —
  necesario porque los merges de Compose son aditivos: omitir una clave en el
  overlay no la borra, hay que reemplazarla explícitamente.
- Anula los `ports` de `frontend` (deja de exponer `:80` al host — en infra
  compartida el único que publica puertos es el reverse-proxy de infra).
- Desactiva `database`/`rabbitmq` locales con un profile inerte
  (`disabled-in-shared-infra`) para que un `up -d` sin listar servicios no los
  levante por accidente.
- **Topología de red (split, ver README de infra):** `gateway` → red privada
  de la app + `proxy_net` (con alias `<app>-gateway` y, transitoriamente,
  `<app>-frontend`); `frontend` → red privada SOLA; `backend`/`scheduler` →
  red privada + `data_net`. El frontend no toca `proxy_net` (no habla con el
  edge directo) ni `data_net`. Las redes `proxy_net`/`data_net` son externas
  (las crea el repo de infra). Desde 1.9.0 el reverse-proxy compartido debería
  apuntar a `<app>-gateway`; el alias `<app>-frontend` sobrevive una versión
  para no romper Caddyfiles de infra ya escritos.

**Cada fork que use este overlay debe:** (1) **arrancar con `-p <appname>`
único** — eso hace su red privada `<appname>_app_network` y deriva el alias de
`frontend` en `proxy_net` (`${COMPOSE_PROJECT_NAME}-frontend`, ej.
`ong-frontend`), evitando que el DNS interno colisione con otra app (ver
[`infra` README, "Topología de red"]); (2) setear `DATABASE_URL`
en el `.env` del host (gitignored; nunca en `.env.backend`, que está trackeado) apuntando al Postgres compartido (`postgres`), no a `database`.

> **Gotcha — colisión de alias en `proxy_net`:** `proxy_net` es externa y
> compartida entre TODOS los `-p` del VPS. Si dos apps (o prod/staging de la
> misma app) registraran el mismo alias fijo, el DNS interno de Docker hace
> round-robin entre ambas → el reverse-proxy rutearía tráfico de una al
> frontend de la otra. Por eso el alias se
> deriva de `${COMPOSE_PROJECT_NAME:-app}` en vez de hardcodearse: con `-p
> ong` da `ong-frontend`, con `-p ong-staging` da `ong-staging-frontend` —
> nunca colisionan.

Es reversible: si una app deja de usar infra compartida, simplemente usa la lista `prod`
(`./oliva compose-files prod`): los archivos `shared.yml` no entran ahí.

**Names on the shared networks (X35, since 1.14.0).** A container on its app network and on `data_net` or
`proxy_net` is answered, for a name both have, from the first network in name order: for an app named after
"d", `data_net` comes first. So another project's container answering `postgres`, `realtime` or one of this
app's service names on `data_net` would take this app's connections. `scripts/lib/shared-names.sh` checks it
from `docker inspect` (Docker 25+): a name of this stack (or one of Oliva's service names) answered there by
another project, or infra's `postgres`/`rabbitmq` answered by anything but infra's project, stops both deploys
before `down`; `verify` step `names` and `doctor` say it too. Infra's project is `infra`; another name:
`OLIVA_INFRA_PROJECT=<project>` in the host's `.env`. A container started with `docker run` (no project) counts
as an owner of its own. The fix is the message's: rename, or take the other container off that network. The
lasting fix (a shared network per project) is the `oliva-shared-infra` kit's, not done yet.

### Runbook de deploy con infra compartida (pasos manuales por app)

Estos pasos se repiten en **cada** deploy de **cada** fork sobre infra
compartida. El código viene del `git pull`, pero estos NO (o requieren un valor
único por app):

> **Atajo para redeploys:** los pasos 1, 5 y 6 (pull + build + up) están
> envueltos en `scripts/deploy.sh`. Después del setup inicial (pasos 2-4, que
> se hacen una sola vez por app), cada redeploy es solo:
> `cd ~/<app> && ./scripts/deploy.sh` (toma el `app_name` del nombre del dir;
> hace `down` antes del `up` para no dejar containers stale). Si la app usa
> cron (o colas), declararlo en el `.env` del host: `COMPOSE_PROFILES=cron`
> (o `queues,cron`) — el script no se edita; si el crontab tiene tareas y el
> profile falta, avisa al final. Los pasos de abajo quedan
> como referencia de qué hace cada cosa.

1. **En el VPS, traer el código:** `cd ~/<app> && git pull`.
2. **Create `.env`** (gitignored → it does NOT come with the pull): `./oliva env init`.
   It copies `.env.example` and generates every secret. In shared infra the
   `POSTGRES_*` values stay unused (there is no local `database`), but the file must
   exist: Compose interpolates it and it is the base `env_file`.
3. **Provisionar la base** en el Postgres compartido, desde `~/infra`:
   `./scripts/provision-postgres.sh <app>_db <app>_user` → imprime el
   `DATABASE_URL` con la password generada (guardarla en el gestor de claves).
   El script ya crea la extensión `vector` como superuser (ver nota pgvector
   abajo).
4. **Set `DATABASE_URL`** in `~/<app>/.env` (the host's, gitignored): replace the
   line with the provisioned URL (host `postgres`, `<app>_user`, `<app>_db`). Never in
   `.env.backend`: it is tracked. `./oliva env check` then reports
   `database  REPLACED (points at "postgres" …)`, which is the expected line here.
   `deploy.sh` runs the same check before stopping anything and **aborts** on a secret
   that is missing, a placeholder or publicly known.
   - **If the app uses queues** (profile `queues`): give it a vhost of its own on the
     shared broker, from `~/infra`: `./scripts/provision-rabbitmq.sh <app> <app>_user`,
     and put the printed `RABBITMQ_DSN` in the same `.env`, with `COMPOSE_PROFILES=queues`.
     Every app inherits the same queue names from Oliva (`ingest`, `enrich`, `failed`):
     two apps on the default vhost `/` consume each other's messages, silently.
     `deploy.sh` **aborts** when the worker would run on `/` of the shared broker.
5. **Build:** `OLIVA_STACK=prod docker compose $(./oliva compose-files shared) build`.
6. **Up** (project name `-p <app>` ÚNICO, los 3 overlays; sin listar servicios,
   el profile inerte ya excluye `database`/`rabbitmq`; el alias de `frontend`
   en `proxy_net` se deriva solo de `-p <app>`, no hace falta tocar nada):
   `OLIVA_STACK=prod docker compose -p <app> $(./oliva compose-files shared) up -d`.
7. **Migrations:** automatic. The one-shot `migrate` service waits for the shared Postgres
   and applies them before anything PHP starts; a failure fails the deploy (`up --wait`)
   with its log. To double-check nothing is pending:
   `docker exec <app>-backend-1 bin/console doctrine:migrations:status`.
8. **JWT keys:** `./oliva env init` (step 2) creates them in `./secrets/jwt` (gitignored,
   owned by you, mounted read-only into every PHP service), encrypted with `JWT_PASSPHRASE`.
   **Back up** `~/<app>/secrets/jwt/{private,public}.pem` and `JWT_PASSPHRASE` to the
   password manager. They persist and are never regenerated (recreating containers logs
   nobody out). To restore on a new host: put the `.pem` files there before `env init`.
9. **Health:** `docker exec <app>-backend-1 curl -s http://localhost/health` → `{"status":"ok"}`.
10. **(Opt-in) Levantar el stack de staging:** staging es una app aparte en el VPS
    con su propia DB desechable. Ver **"Runbook de staging"** más abajo.
11. **(Cuando haya dominio)** vhost en `~/infra/caddy/Caddyfile` apuntando al
    alias `<app>-gateway` (desde 1.9.0; el `<app>-frontend` queda como alias
    transitorio una versión) + `docker exec infra-reverse-proxy-1 caddy reload`.
12. **Smoke de flujos de negocio:** correr la collection Bruno de la app (`api/`,
    si existe) contra el entorno recién levantado — apuntar `{{base_url}}` al host
    correcto (público tras el paso 11, o `http://localhost` local) y verificar que
    login + los flujos de dominio responden OK. Simétrico al `oliva-seed` del
    runbook de staging: el health check confirma que el proceso arranca; la
    collection confirma que el dominio funciona end-to-end. Es opt-in y por app —
    Oliva no shipea la collection (los requests son 100% dominio, ver tabla de
    stack del README).

> **Gotcha pgvector / shared-infra:** en standalone la app conecta como el
> superuser del Postgres local, así que la migración que hace
> `CREATE EXTENSION vector` funciona. En shared-infra conecta como `<app>_user`
> (no-superuser) y esa migración falla con *"permission denied to create
> extension"*. Por eso `provision-postgres.sh` crea la extensión como superuser
> al provisionar; la migración la encuentra con su `IF NOT EXISTS` y hace no-op.

### Runbook de staging (pasos manuales, primera vez)

Staging es **una app más** en el VPS: misma infra compartida, pero DB propia
desechable y project name propio (`-p <app>-staging`). No interfiere con el
stack de producción.

> **Atajo para redeploys:** `./scripts/deploy-staging.sh` (build + up, which migrates
> through the `migrate` service, + `oliva-seed`, in one call). Los pasos de abajo
> documentan el setup inicial (una sola vez) y la lógica de cada paso.

1. **Provisionar la DB de staging** en el Postgres compartido, desde `~/infra`:
   `./scripts/provision-postgres.sh <app>_staging_db <app>_staging_user`
   → imprime el `DATABASE_URL` con la password generada (guardarla en el
   gestor de claves). El script crea la extensión `vector` como superuser.
   **If the app uses queues**, staging also needs a vhost of its own:
   `./scripts/provision-rabbitmq.sh <app>_staging <app>_staging_user`. Without it, staging
   inherits production's `RABBITMQ_DSN` and **its worker consumes production's messages**
   (measured: a message dispatched by production was handled by the staging worker,
   against the staging database). `deploy-staging.sh` aborts when staging and production
   resolve the same broker and vhost.
2. **Create `.env.staging`** (gitignored: it does NOT come with the pull): `./oliva env init --staging`.
   It writes staging's **own** secrets there (`APP_SECRET`, `JWT_PASSPHRASE`, the Mercure keys, and every
   `gen:` secret of the app's `env.manifest`) and staging's own JWT key pair in `secrets/jwt-staging`, which
   the staging level (`compose/backend/staging.yml`, `compose/scheduler/staging.yml`) mounts instead of production's. Never copy production's: until 1.14.0 staging ran
   on them, and a token staging signed was valid in production (X36). Then set in `.env.staging`:
   `DATABASE_URL` (the URL the previous step printed: host `postgres`, `<app>_staging_user`,
   `<app>_staging_db`), with queues the staging `RABBITMQ_DSN`, and every other variable of the app's
   `env.manifest` (and what `compose.app.yml` interpolates), even to production's value: staging does not
   inherit them unseen. `./oliva env check --staging` lists what is missing; it errors on a secret equal to
   production's, a copied key pair, production's database, and the staging deploy stops on the same before
   `down`. Back up `.env.staging` and `secrets/jwt-staging` like production's.
3. **Build + up** (project name `-p <app>-staging`, staging as an app on shared infra). `up -d --build`
   builds every service with a `build:` section (tags `<app>-staging-<service>:staging`, target `staging`);
   services are not listed on purpose (see the gotcha below):
   ```bash
   OLIVA_STACK=staging docker compose -p <app>-staging $(./oliva compose-files staging) up -d --build
   ```
   The list starts with `--env-file .env --env-file .env.staging` (interpolation reads both, `.env.staging`
   last); the services load `.env` → `.env.backend` → `.env.staging`, so `.env.staging` wins.
   `APP_ENV=staging` is set by the staging level (`compose/<slot>/staging.yml`) through `environment:` (not env_file: see the
   precedence gotcha below).
5. **Migrations:** automatic, by the `migrate` service, on the staging database (`.env.staging`
   loads last). To check:
   `docker exec <app>-staging-backend-1 bin/console doctrine:migrations:status`
6. **Seeding:** `oliva-seed` (since 1.12.0, the backend contract's Seed hook) exists in the
   staging and dev images only; the production image has neither it nor the fixtures bundle.
   It replaces the data (fixtures purge first), harmless on the disposable staging database:
   ```bash
   docker exec <app>-staging-backend-1 oliva-seed
   ```
7. **Health:** `docker exec <app>-staging-backend-1 curl -s http://localhost/health`

Para reiniciar con datos frescos: `SKIP_PULL=1 ./scripts/deploy-staging.sh`.
Para bajar staging (preserva el volumen de la DB desechable): `./scripts/down-staging.sh`
(o `./scripts/down-staging.sh <app>`; análogo a `down.sh` pero con el stack `staging`
y project name `<app>-staging`). Para purgar también el volumen:
`docker compose -p <app>-staging $(./oliva compose-files staging) down -v`.

> **env_file de staging:** each slot's `staging.yml` usa `env_file: !override`
> (Compose >= 2.24; Oliva requires 2.26.0) para REEMPLAZAR (no concatenar)
> la lista del base. Sin `!override`, Compose concatena listas → `.env`/`.env.backend`
> aparecerían duplicados. Con él, la lista queda `[.env, .env.backend, .env.staging]`
> y `.env.staging` carga último, pisando `DATABASE_URL`.

> **Gotcha — precedencia de `APP_ENV` (la saga que costó 3 capas):** en Compose,
> `environment:` > `env_file:` > `ENV` horneado en la imagen. `compose/backend/prod.yml` (and the scheduler's)
> hardcodea `environment: APP_ENV=prod` en backend/scheduler — sin un
> override explícito en el nivel staging, ese `environment:` pisaba
> `.env.staging` (env_file) Y el `ENV` del Dockerfile, pese a apilarse encima.
> Síntoma real: `fixtures:load` fallaba con "command not defined" porque
> `prod` no está en `bundles.php`. Por eso `compose/<slot>/staging.yml`
> fija `environment: [APP_ENV=staging]` explícito en backend/scheduler, y el
> stage `staging` del Dockerfile borra el `.env.local.php` heredado
> de prod (otra capa que pisaba el entorno). Regla general para diagnosticar
> cualquier env var que no toma el valor esperado: primero
> `docker exec <c> printenv VAR` + `docker compose ... config` (de qué capa
> sale), recién después editar.

## Variables de entorno

Ver `.env.example` como referencia. Agrupadas por servicio:
- **DB — standalone (en `.env`)**: `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`, `POSTGRES_VERSION` y `DATABASE_URL` (la lee Doctrine). `./oliva env init` deriva `DATABASE_URL` de los `POSTGRES_*`; `env check` avisa si dejan de coincidir.
- **DB — infra compartida (también en `.env`, el del host)**: `DATABASE_URL` apunta al `postgres` compartido. `env check` lo anuncia como slot `REPLACED`.
- **Mercure**: `MERCURE_URL`, `MERCURE_PUBLIC_URL`, `MERCURE_PUBLISHER_JWT_KEY`, `MERCURE_JWT_SECRET`, `CADDY_MERCURE_URL`, `CADDY_MERCURE_PUBLIC_URL`
- **RabbitMQ**: `RABBITMQ_USER`, `RABBITMQ_PASSWORD`, `RABBITMQ_DSN`
- **JWT**: `JWT_PASSPHRASE`

## Environment contract (rules for whoever edits configuration)

Since 1.6.0. Until then `.env.backend` (tracked, loaded after `.env`) carried `APP_SECRET`,
`JWT_PASSPHRASE` and the Mercure keys, so every app ran on values that are public in git and
whatever was written in `.env` was ignored, with no error anywhere. Design and reasons:
`docs/roadmap/epics/E-config-contract.md`.

- **A secret lives in `.env` and nowhere else.** Never in `.env.backend`, `.env.frontend`,
  `backend/.env` or a compose file. A tracked file gets a placeholder at most.
- **A variable "doesn't take"? Run `./oliva env check` before editing anything.** It reads what
  Compose *resolves* for each service and says which layer wins. Do not "fix" a container that
  won't start by copying the secret into a tracked file: CI goes red (job `env-contract`) and
  the value is public from the first push.
- **A new variable is declared in `env.manifest`** (the app's; `scripts/oliva/env.manifest` is
  Oliva's) in the same commit that adds it to `.env.example`: `NAME SLOT KIND VALUE`. Kind
  `secret` with `gen:hex32` if it can be generated, `secret` with `-` if a person provides it
  (an API key), `plain` if it isn't secret. Then `env init` and `env check` cover it.
  **A secret shaped as a DSN** (`MAILER_DSN`, `TELEGRAM_DSN`) is still `secret`: no placeholder
  parses as a real DSN (a production build that warms its cache would break on one), so `env
  check` accepts `null://…` — Symfony's own no-op transport, Mailer's and Notifier's alike — as
  the one neutral value a tracked file may hold for it. Declaring it `plain` to dodge the check
  takes the variable out of every secret protection (the tracked-file scan, the by-value leak
  search, staging's own secrets): never do that for a credential, even to unblock a build.
- **`./oliva env init` instead of `cp .env.example .env`**, and again whenever `env check` says
  so. It only touches what is missing, a placeholder or publicly known, and it re-encrypts the
  JWT key when the passphrase changes. Never change `JWT_PASSPHRASE` by hand: the key stays
  encrypted with the old one and every login fails with nothing wrong at boot.
- **Database and broker passwords are bound to their data volume.** Changing the variable alone
  locks the app out of its own data. `env init` won't do it once a volume exists and prints how.
- **Production refuses public secrets.** `deploy.sh` aborts before `down` (the running stack
  keeps serving), and the backend image refuses to start with `APP_ENV=prod`. There is no switch
  to turn either off. The fix is always `./oliva env init` on that machine.
- **An absent slot's variables are not this app's concern** (since 1.15.0): `env init` does not generate them,
  `env check` does not read them and says so once per slot (`queue  absent: its variables are not read nor
  generated (RABBITMQ_USER …)`); their lines stay in `.env.example`, inert. With the backend absent there is no
  JWT key pair, and no `secrets/jwt`. One exception: realtime absent under Oliva's default backend keeps its
  Mercure keys demanded, because that backend signs Mercure tokens with `MERCURE_JWT_SECRET` hub or not, and
  refuses a placeholder in production.
- **A frontend variable goes in `.env.frontend`** (non-secret) or in `environment:`. The
  frontend container does not load `.env`.

## Health check y CI

- `GET /health` → `{"status": "ok"}` (`backend/src/Controller/HealthController.php`).
- `.github/workflows/ci.yml`, job `env-contract` (sin build): `./oliva env init` + `env check` sobre los stacks dev y prod (since 1.14.0 also staging: `env init --staging`, `env check --staging`). Rojo si un archivo trackeado lleva un secreto real o pisa a `.env` con un placeholder o un valor públicamente conocido.
- `.github/workflows/ci.yml`: build de imágenes, levanta los servicios (el servicio `migrate` aplica las migraciones; el CI chequea que no quede ninguna pendiente), chequea `/health` y `/.well-known/mercure`, valida el schema de Doctrine y corre los tests del backend (`oliva-test`; en el default, PHPUnit). Job adicional de lint de Dockerfile con hadolint. Since 1.13.0 a first step reads `.oliva-app`: with `backend=custom` the PHP steps are skipped, a notice in the run says which, and hadolint on `backend/Dockerfile` does not block.
- `.github/workflows/ci.yml`, job `conformance` (since 1.12.0): builds the `prod` and `staging` backend images and runs `./oliva conformance` on them, the backend contract tested from outside (`docs/oliva/backend-contract.md`). Red when a mandatory clause fails (a `/health` that touches the database, a migrate that is not idempotent, a seed in the production image, a server that ignores SIGTERM…). Not part of `./oliva verify`, to keep the dev loop fast: run it locally when you touch the backend's lifecycle.

- Since 1.14.0 the builds take their files and targets from `./oliva compose-files <stack> --github-output` (every image with `build:`, the app's layer included; `OLIVA_STACK` per step); the `tests` job runs `OLIVA_VERIFY_ONLY=layer ./oliva verify` after `up --wait`; job `lint-layer` runs hadolint on the Dockerfiles the app's layer builds, never blocking; `image-scan` covers the layer's pulled images. Oliva's own jobs `app-layer` (a born app with a service of its own) and `compose-ends` (Compose 2.26.0 and the runner's) say "nothing to do" in an app.

## Protocolo de explicaciones conceptuales

Cuando el usuario pide que se le explique un concepto (`"explicame X"`, `"enseñame X"`), el agente debe:
1. Agregar la explicación al **final** de `docs/concepts.md` (el glosario de la app) como una nueva sección `## NombreDelConcepto`.
2. Commitear `docs/concepts.md` junto con el trabajo en curso (o en un commit separado si el usuario lo pide).
3. No repetir explicaciones ya presentes — si el concepto ya está en `docs/concepts.md` o en `docs/oliva/concepts.md` (el glosario del framework), referenciarlo.

`docs/concepts.md` es acumulativo: nunca se borra contenido, solo se agrega. `docs/oliva/concepts.md` es de Oliva: una app no lo edita.

## Protocolo de commits del agente

Para proyectos multi-sesión o de trabajo autónomo, `agent-commits.md` en la raíz del proyecto registra cambios del agente con formato detallado. **No se anota cada commit**: cuando el agente haga un cambio que le parezca interesante (una decisión de diseño, un fix con *por qué* no obvio, algo que afecte cómo se opera el proyecto), **le pregunta a Marcos si lo registra** — Marcos decide. Lo rutinario no se anota ni se pregunta.

### Formato

```markdown
## [PASO X.Y] <título del commit>
**Hash:** `<hash completo>`
**Rama:** `<rama>`
**Fecha:** <fecha>

### Cambios
| Archivo | Tipo | Descripción |
|---|---|---|
| path/archivo | nuevo/modificado/eliminado | qué hace |

### Justificación
<por qué se tomaron estas decisiones, qué problema resuelven, qué alternativas se descartaron>
```

### Reglas
- Registrar **todos** los archivos modificados, no solo los principales.
- La justificación debe responder **por qué**, no solo describir el qué (eso ya lo hace la tabla).
- Si un cambio resuelve un problema encontrado durante la ejecución (no previsto en el plan), documentarlo explícitamente.
- El commit de git y la entrada en `agent-commits.md` van en el **mismo commit**.

## Comandos del agente

Ver `agent-commands.md` en la raíz del proyecto para los comandos que el usuario puede invocar en el chat (protocolos de reinicio de sesión, etc.).

## Chequeos de sanidad (inicio y cierre de sesión)

Correr al **inicio** de cada sesión antes de tocar código:

```bash
./oliva doctor
```

Colapsa rama, status, log, `docker compose ps`, estado de migraciones, el entorno que Compose
resuelve (`env check`: secretos faltantes o públicos, slots reemplazados), `deps.sh due`,
acciones de upgrade pendientes en esta máquina (`sync.sh pending`; se reconocen con `./oliva ack`)
y (si el repo es un fork, detectando el remote `oliva-upstream`) `sync.sh check` en
una sola llamada read-only (lo único que escribe es `.oliva/acked-version` la primera vez, gitignored).
Ningún paso lo aborta — ni con Docker abajo.

`deps.sh due` (dentro de `doctor`) reporta DOS cadencias: el ciclo de deps (frescura, ~45 días → `report`/`update`)
y el audit de CVEs (seguridad, ~7 días → `scripts/oliva/deps.sh audit`, que corre composer +
yarn audit + Trivy sobre las imágenes base). Si el audit avisa que TOCA, correr `deps.sh audit`
— un CVE no espera al ciclo de 45 días. Ver `docs/oliva/actualizaciones.md` ("El aviso por advisory").

En un **fork**, `doctor` agrega el chequeo de `sync.sh check` (¿Oliva avanzó?) automáticamente.
Si deps o sync avisan, mencionárselo a Marcos al arrancar — no ejecutar el ciclo ni el audit sin que lo pida.

Verificar al **cierre** de sesión antes de cortar:

```bash
git status -s                      # sin archivos sin commitear (salvo intencional)
git log --oneline -3               # último commit con mensaje claro
```

Si el proyecto usa `agent-commits.md`, verificar si el último commit merece una entrada (si es un cambio interesante, agregar; si es rutinario, omitir).
