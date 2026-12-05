# Epic — The backend slot: split the lifecycle, write the contract, make replacement declared

> **Status:** phase A ✅ released in **1.11.0** (2026-11-20, CI green;
> [`E-backend-slot-runbook.md`](E-backend-slot-runbook.md)). Phase B ✅ released in **1.12.0**
> (2026-11-20, CI green on the branch, run 44810961331; decisions QB1–QB4, runbook
> [`E-backend-slot-runbook-b.md`](E-backend-slot-runbook-b.md)). Phase C: step 0 done (inventory,
> C3 spike, open questions QC1–QC9 under "Phase C step 0"); decisions QC1–QC10 taken (2026-11-27; QC10 from step 6), runbook [`E-backend-slot-runbook-c.md`](E-backend-slot-runbook-c.md); ✅ released in **1.13.0**, fixed in **1.13.1** (X29, X30).
> Phase D (the app's compose layer, X27): step 0 measurements M1–M21, decisions OD1–OD11 (2026-12-03), runbook
> [`E-backend-slot-runbook-d.md`](E-backend-slot-runbook-d.md); ✅ released in **1.14.0** (2026-12-05, CI green on the
> branch, runs 47400027184 and 47471589143; M12b measured with the final code). **Phase D** (services of the app's own in every stack, friction X27; 1.14.0): runbook [`E-backend-slot-runbook-d.md`](E-backend-slot-runbook-d.md); step 0 measured (M1–M17), deciding OD1–OD11 ("Decisions for phase D"); X33 ships first as 1.13.2 ·
> Branch `feat/backend-slot` · **Origin:** roadmap item 2, "The backend: the
> hardest slot", and friction X16 (the phase-3 probe of `E-unbundle-roles.md`). Written
> 2026-11-20 against `main` at `6230607` (1.10.0), after reading the code, measuring the
> built images, and contrasting an external list of considerations (the "refuerzo" notes,
> referenced below by their ids D1–D4, A1–A10, B1–B12, C1–C10).

## The problem in one paragraph

The probe proved that the backend's **HTTP contract** is already replaceable: a non-PHP
server behind `GATEWAY_BACKEND_UPSTREAM` served `/health`, `/api` and `/` with the PHP
backend stopped. Everything else is not. The `backend` service carries two roles, the
**HTTP server** and the **database lifecycle** (wait-for-db, migrations, JWT keys), started
by a PHP entrypoint; Oliva's tooling (`verify`, `doctor`, `deploy-staging`, CI, `deps`,
the guards) reaches into the PHP container by name; and the files that would have to change
are Oliva's (`owned-paths.txt`). A replaced backend today *looks* clean and silently drops
the schema, the seed, and every check. That is a silent failure by Oliva's own rule.

## Findings (2026-11-20)

### Measured

| # | Finding | How |
|---|---|---|
| M1 | **A failed migration is reported as a successful deploy** in the default app (no `queues`/`realtime` profile). The entrypoint exits, `restart: unless-stopped` loops it, and `up -d` returns 0, so `deploy.sh` prints `>> OK`. With a dependent service (worker/relay `depends_on: service_healthy`) the same `up -d` fails loudly. Whether a deploy is loud depends on which profiles are on | throwaway compose: crash-looping service, `up -d` rc=0; same with a `service_healthy` dependent, rc=1 `dependency failed to start` |
| M2 | **The PHP containers ignore SIGTERM.** The image has no `pcntl`; PHP is PID 1 in `worker` and `realtime-relay` (`exec php …`). PID 1 without a handler ignores SIGTERM, so every `down`/deploy waits the full 10 s and SIGKILLs (exit 137), mid-message if one is in flight. Messenger's graceful stop needs `pcntl` (`Console\Application`: "Signals are not supported…") | `docker stop` on a PHP PID 1, directly and through `docker-entrypoint`: 10.1 s, exit 137 both times; `php -m` |
| M3 | **The seed guard is structural and holds.** `doctrine:fixtures:load` does not exist in the `prod` image (`command not defined`, rc 1) | `bin/console` in `oliva-backend:prod` |
| M4 | **Production runs FrankenPHP worker mode, dev runs classic.** `FRANKENPHP_CONFIG="import worker.Caddyfile"` in `frankenphp_prod` (and so staging), `""` in `frankenphp_dev`. A request-isolation leak can never show in dev. Symfony does reset services between requests (`services_resetter` in `HttpKernel\Kernel::boot`) | Dockerfile; vendor |
| M5 | No migration lock: `doctrine/migrations` 3.9.8 takes no advisory lock. Migrations run on **every** start of the backend container (restarts included), again in `deploy-staging.sh` (`docker exec … migrate`), and again in CI | grep of vendor; scripts |
| M6 | The backend healthcheck is **not** `/health`: the image's `HEALTHCHECK` curls Caddy's admin `:2019/metrics`, which proves Caddy is up, not that PHP or the app answer. "Migrates before it reports healthy" holds only because the entrypoint migrates before `exec frankenphp` | Dockerfile, compose files |
| M7 | Symfony reads `SYMFONY_TRUSTED_HOSTS` natively (`trusted_hosts` defaults to `%env(default::SYMFONY_TRUSTED_HOSTS)%`), like the proxies. Oliva sets no trusted hosts: any `Host` the gateway forwards is accepted | vendor `Configuration.php` |
| M8 | `DATABASE_URL`'s Doctrine-only parameter is redundant in the default: `doctrine.yaml` already sets `server_version: '15'`, yet the manifest's derivation and `~/infra/scripts/provision-postgres.sh` both append `?serverVersion=15&charset=utf8` | manifest, doctrine.yaml, infra script |

### Read, not measured

- **Hidden couplings X16 did not list:**
  - `backend/frankenphp/known-public-secrets.sha256` is read by `env-check.sh` (every
    `env check`, `verify`, deploy) and is a build context of `realtime/`. A fork that drops
    Oliva's `backend/frankenphp/` breaks the env contract and the hub's build.
  - `env-check.sh` reads secrets from the service **named** `backend` and checks JWT keys
    at `backend/config/jwt` and `secrets/jwt`.
  - The queue and realtime guards grep **PHP** (`messenger.yaml`, `#[AsMessage]`,
    `Symfony\Component\Mercure` in `backend/src`). Against a non-PHP backend they are
    blind and pass: a guard that passes on what it cannot see is a silent failure.
  - `deps.sh`, `release.sh` (`composer audit`), `lib.sh`, `test-db.sh`, the CI jobs
    (migrate, schema, phpunit, worker-mode, APP_ENV) all assume composer/Symfony.
  - `deploy.sh` prints the last log lines of `backend` and `gateway` on failure, by name.
- **The queue protocol is PHP-only.** No serializer is configured, so Messenger uses
  `PhpSerializer`: the worker is coupled to the backend's language by construction. The
  relay too (it unserializes a PHP `Update`).
- **Doctrine transport redelivery:** a relay SIGKILLed mid-handle (M2) leaves its row
  marked delivered until `redeliver_timeout` (Messenger's default is 3600 s). To measure:
  the worst case is a realtime event delayed an hour after a deploy.
- **Shared infra:** the backend joins `data_net`, shared by every app. A container of
  another app is inside `PRIVATE_SUBNETS` and could reach this backend by IP with a forged
  `X-Forwarded-For`. Same owner for every app today, so a threat-model note, not a fix.
- FrankenPHP (Go) handles SIGTERM itself; whether in-flight requests complete within
  Compose's 10 s is not measured.

### What the roadmap says that is no longer true

- Slots table, backend row, "Today": "carries the realtime hub" — not since 1.10.0.
- "The backend: the hardest slot": "the dev healthcheck is `kill -0 1`" — that is the
  worker/scheduler/relay healthcheck; the backend's is `:2019/metrics` (M6), also not real.

## Contrast with the "refuerzo" notes

| Id | Verdict | Why |
|---|---|---|
| Premise "fix the default before writing the contract" | **Adopted** | M1, M5, M6 are exactly the default not honouring the contract the epic wrote in 1.9.0 |
| D1 schema = implementation | **Adopted** | Already implied by Database being backend-tied. Consequence written loud: replacing the backend is a greenfield choice made at birth, not a migration path |
| D2 taxonomy | **Adopted, reshaped** | Not a fourth state. The real gap is the *family*: worker, scheduler, relay, queue and database are backend-tied, so they follow the backend's state. See decision Q2 |
| D3 worker vs classic | **Answered by the code** | Prod is already worker mode (M4). The open point is dev/prod parity, not the choice |
| D4 contract for discipline first | **Adopted** | The contract's first beneficiary is the default (M1, M2, M6). Minimal honest contract over complete fiction |
| A1 migrations out of startup | **Adopted, stronger** | Beyond replicas (Oliva runs one): it is X16's core coupling, and the source of M1. Lock as belt only |
| A2 JWT/Mercure out of the entrypoint | **Partly wrong** | "Every recreation invalidates sessions" is false: keys persist in `./secrets/jwt` (prod) and the `backend/config` bind mount (dev), and `env check` verifies the passphrase opens them. The Mercure key is never generated in the entrypoint. Moving key generation to `./oliva env init` is still right (provisioning, not boot; lets worker/relay mount keys). `kid` rotation: **deferred**, no current need |
| A3 liveness vs readiness | **Adopted, simplified** | `/health` stays liveness without I/O, and becomes the healthcheck (M6). The DB gate is the migrate step completing, not a readiness endpoint |
| A4 trusted proxies/hosts | **Mostly done in 1.9.0**; trusted hosts **adopted** | CIDR (`PRIVATE_SUBNETS`), bounded headers (`for, port, proto`), no published backend port: already true. Missing: trusted hosts (M7) |
| A5 SIGTERM | **Adopted, confirmed broken** (M2) | |
| A6 request isolation | **Adopted as a test** | Symfony resets; the gap is that dev never exercises worker mode (M4) |
| A7 connection budget | **Deferred** | Real in shared infra; there is no VPS. One line in the database contract |
| A8 correlation id | **Out of scope** | An observability item across all slots, not the backend's |
| A9 timezone | **Moot under D1** | Two writers to one schema is exactly what D1 rules out |
| A10 pgvector | **Already decided** | First migration (standalone) and provisioning (shared infra). Under a replaced backend the extension is the database slot's, not a migration's |
| B1 behaviour, not connectivity | **Adopted** as the contract's preamble | |
| B2 runtime contract | **Adopted, minimal** | Image, targets, PID 1 signals, stdout logs, writable paths |
| B3 request isolation | **Default-only clause** | A Go server gets it free; it is the default's discipline |
| B4 database contract | **Adopted, short** | |
| B5 queue | **Declare only** | Worker is language-coupled (PhpSerializer). Declared, not redesigned |
| B6 realtime | **Mostly done in 1.10.0** | SSE through the gateway measured; the relay on a Doctrine transport is an outbox. New: a replaced backend publishes to the hub directly (HTTP POST + JWT) |
| B7 OpenAPI | **Deferred** | Matters when frontend and backend are replaced independently |
| B8 seed | **Adopted** | Keep the structural guard (M3); generalise it to "the prod image has no seed entrypoint" |
| B9 error envelope | **Adopted, small** | The gateway answers its own HTML 502 on `/api` |
| B10 combination matrix | **Adopted**, inside Q2 | |
| B11 ownership by layers | **Adopted, simplified** | Ownership by slot state, not five categories |
| B12 CORS | **One line** | |
| C suite | **Adopted, subset**, and the key rule: the default must be able to fail it | C1, C3, C4, C9 + liveness, signals, migrate exit codes. C5, C6, C8 default-only or deferred |

## Symfony 8.4 LTS and this epic

`E-symfony-8-4-lts.md` targets 8.4 (≈ Nov 2027) for 8.1's HTTP-less applications and 8.2's
per-component bundles. They help **one axis** of this problem and not the other:

- **Splitting roles inside the PHP default: yes.** A migrate job, the worker, the relay and
  the scheduler are HTTP-less workloads; under 8.4 they boot without `HttpKernel`.
- **Replacing the backend with another stack: no.** That is about the contract, the
  tooling and ownership, none of which depends on how Symfony boots.

So this epic does not wait for 8.4. It should produce the **shape 8.4 slots into**: one
image, several entrypoints (`server`, `migrate`, `seed`, `consume`, `relay`, `cron`), each
its own process. When 8.4 lands, the non-HTTP entrypoints get lighter with no change to the
contract, the compose files or the tooling. Claims about 8.1/8.2 are from the stub's
sources and must be re-checked against symfony.com before that epic starts.

## Proposed design

### 1. The backend lifecycle leaves the server's entrypoint

- A one-shot **`migrate`** service: the backend image, command `oliva-migrate`
  (wait-for-db, then the migrations, as an advisory-lock-guarded run), `restart: "no"`.
- `backend` depends on `migrate: service_completed_successfully`; so do worker, relay and
  scheduler. A failed migration stops the stack from coming up instead of crash-looping.
- `deploy*.sh` use `up -d --wait`: a deploy is OK only when every healthcheck is green
  (fixes M1 for every profile combination).
- JWT key generation moves from the entrypoint to `./oliva env init`, which already owns
  the passphrase and re-encrypts the key.
- The backend healthcheck becomes `GET /health` on the app itself (M6).
- The entrypoint keeps only the production secret refusal.

### 2. Signals

`pcntl` in the base image, so Messenger stops between messages on SIGTERM. Then
`stop_grace_period` sized to the relay's notify wait. Measured before and after (M2).

### 3. The contract, written as a template the app fills (the "universal template")

Not prose. A **mandatory**, machine-checked card, because a replacement that skips part of
it fails silently somewhere. The default fills it out of the box; a replacement must.

| Clause | Requirement | Checked by |
|---|---|---|
| Image | `backend/Dockerfile` with slot-neutral targets `dev`, `prod`, `staging` (renamed from `frankenphp_*`) | compose build |
| Server | default command serves HTTP on `:80`, no TLS; `GET /health` → `200` JSON, no I/O, no auth | healthcheck, `verify` via the gateway |
| Migrate | executable `oliva-migrate` in every target: idempotent, non-zero on failure, safe if run twice concurrently (may be a no-op that exits 0) | the `migrate` service, conformance |
| Seed | executable `oliva-seed` in `staging` (and `dev`) only; **absent from `prod`** | conformance: `prod` image → not found |
| Signals | SIGTERM stops cleanly within the grace period | conformance |
| Logs | stdout/stderr | conformance |
| Proxies | trusts `X-Forwarded-*` from private networks only; honours `SYMFONY_TRUSTED_HOSTS` or equivalent | conformance (forged header from outside) |
| Database | accepts a plain `postgresql://` URL with no driver-specific parameters | conformance |
| Realtime | publishes by HTTP POST + JWT to `MERCURE_URL`, or not at all | declared |
| Queue / worker / scheduler | a replaced backend brings its own or runs without them | declared, see Q2 |

### 4. Replacement is declared, not inferred

The roadmap says "replacement is inferred there, not yet declared". This epic makes it
declared: the slot state lives in the app's marker (`.oliva-app`, e.g. `backend=external`),
written at birth by `./oliva init --backend=external` (item 3's first service flag).
Everything reads it:

- **`verify`/`doctor`/CI:** contract steps run for every backend; PHP steps run for the
  default and print `SKIP php-version (backend replaced: outside Oliva's net)` otherwise.
  Loud, never silent.
- **Guards:** the queue/realtime guards, blind on a non-PHP backend, become declarations
  (`OLIVA_QUEUE_CONSUMER=external` already exists as the pattern).
- **`sync.sh` and ownership:** `owned-paths.txt` gains slot tags. For an app with
  `backend=external`, Oliva's `backend/Dockerfile`, `backend/frankenphp/`, composer
  tooling and Symfony config stop being owned and stop travelling. Forks are not a
  constraint here (all of them are the maintainer's, none in production): the sync can be
  forceful, with a labelled action.
- **De-coupling first:** `known-public-secrets.sha256` moves out of `backend/frankenphp/`
  to `scripts/oliva/`; `env-check` reads the backend's environment through the slot, not
  the service name, where it matters.

### 5. Small default fixes that ride along

Trusted hosts via `SYMFONY_TRUSTED_HOSTS` (M7); `DATABASE_URL` without `serverVersion` in
the manifest and the infra script (M8); a JSON 502 from the gateway on `/api` and `/health`
when the backend is down (B9); dev in worker mode, or a CI/verify check that exercises it
(M4, pending Q4).

### 6. Conformance suite

A script that tests the backend **from outside**, image and HTTP only, the same for the
default and any replacement, and that the default can fail: liveness without the DB;
`oliva-migrate` twice concurrently; `oliva-seed` missing in `prod`; SIGTERM timing; a
forged `X-Forwarded-For` from outside the private networks; a plain `postgresql://` URL.
It runs in `verify` and CI against the default.

## Decisions (2026-11-20, the maintainer's)

| # | Question | Decision |
|---|---|---|
| Q1 | Schema: contract or implementation (D1) | **Implementation.** Replacing the backend is a greenfield choice at birth; the data loss is stated loudly. Not a migration path |
| Q2 | The backend-tied family | **It follows the backend.** Worker, scheduler and relay are replaced with it or absent. `absent` as a backend state (static site + gateway) is designed for, shipped later |
| Q3 | The template | **Mandatory where silence would hide a failure:** Server, Migrate, Seed, Signals block a deploy; the other clauses warn |
| Q4 | Dev/prod parity of FrankenPHP's mode | **Worker mode in dev too** (FrankenPHP's watcher reloads the workers). If the phase-A gate shows the dev loop degraded, stop and ask; no silent fallback to classic |
| Q5 | Phasing | **Three releases.** A (1.11.0): the default honours its own contract, nothing asked of a replacement. B: the written contract, the conformance suite, slot-neutral targets, decoupling and the small default fixes. C: declared state, `init --backend`, slot-aware ownership and tooling, then the phase-3 probe re-run against it |

**Measured after the decisions (shapes phase A):** with Compose 2.26, a one-shot `migrate`
service plus `depends_on: service_completed_successfully` behaves as needed. `up -d --wait`
returns 0 when it exits 0 and 1 with `service "migrate" didn't complete successfully` when
it fails; a second `up` re-runs it, so `docker compose up -d` still applies a new migration
in dev.

### Decisions for phase B (2026-11-20, the maintainer's)

| # | Question | Decision |
|---|---|---|
| QB1 | Conformance clauses with nothing observable from outside in the default backend: "trusts `X-Forwarded-*` only from private networks" (its effect shows in login throttling, which the default does not ship) and "SIGTERM lets an in-flight request finish" (every default request takes milliseconds) | **Phase B tests what is observable from outside**, the same way for any backend: liveness without the database, `oliva-migrate` (fresh, twice at once, re-run, unreachable database), `oliva-seed` absent from `prod`, idle SIGTERM, plain `DATABASE_URL`, HTTP on `:80`, logs on stdout. The `X-Forwarded-For` half that lives in the gateway (Oliva's) is tested there. The two clauses stay **declared**, verified for the default at release gates. **Not because no second backend exists** (the point of the epic is that one can), but because of ownership and attack surface; the intermediate design below is phase C's |
| QB2 | `SYMFONY_TRUSTED_HOSTS` default | **Unset** (today's behaviour), declared in the manifest; `env check` **warns in production** when it is unset and names the fix |
| QB3 | Where the suite runs | **Always in CI** against the default image, plus **`./oliva conformance [image]`** on demand (what a replaced backend runs). Not inside `verify`: the dev loop stays as fast |
| QB4 | B-F3: how far the gateway trusts `X-Forwarded-*` (decided after step 0) | **Option C: topology-aware default plus a warning.** A standalone production stack trusts no proxy at the gateway (it is the edge, nothing is in front); the shared-infra overlay trusts the private ranges again (the edge proxy is there). `env check` warns on a standalone production stack whose gateway trust was opened again. K10 tests it. `data_net` peers reaching the backend directly stay a threat-model note (every app has the same owner) |

### Phase C design notes (recorded 2026-11-20, to apply when phase C starts)

**A probe for the two declared clauses, without dirtying ownership or growing the attack
surface.** The maintainer's constraint: the system has to be ready for other backends, so
"no second backend exists yet" is not an argument; the real costs are ownership and attack
surface. The intermediate design to evaluate first in phase C:

- **Never routed by the gateway.** It lives under a prefix the gateway does not route
  (`/_oliva/…`; the gateway routes only `/api`, `/health`, `/.well-known/mercure` to
  backends), so even if left on it is unreachable from outside the app's private network.
- **Off unless the conformance harness turns it on**, with a variable only the throwaway
  conformance stack sets (never in dev, staging or production compose files), and the env
  check errors if that variable ever reaches a real stack.
- **In Oliva-owned files, not the app's `src/`.** For the default, served from Oliva's side
  (the backend Caddyfile or a file under `backend/frankenphp/`), so an app never edits or
  owns it. To check first: whether it can exercise Symfony's own trusted-proxy handling
  without living in the app's kernel (if it only reads the environment variable, it tests the
  configuration, not the framework, and says so).
- **For a replacement: recommended, not mandatory.** A replacement that implements it gets
  the two clauses tested; one that does not gets them reported, every run, as "declared, not
  tested". Never silent.
- What it would answer: the client address the backend resolved for a request carrying a
  forged `X-Forwarded-For` (from inside and outside the private ranges), and a request that
  takes a known time (to send SIGTERM while it is in flight).

**The universal template, made concrete at birth.** `./oliva init --backend=external` writes,
in the app's own files, a contract card to fill (mandatory clauses first, then recommended),
with placeholders where a value is needed (the image, the migrate and seed commands, the
health path). Every clause is then visible in three places: the card, `doctor` (which clauses
are mandatory and failing, which recommended and unmet, which declared and untested) and
`verify`/CI through `./oliva conformance`. Mandatory clauses block a deploy (Q3); recommended
ones warn on every run; declared ones are announced on every run. The default backend fills
the card out of the box.

## Phase D measurements (step 0 of runbook D, from 2026-12-02, on 1.13.1)

The questions, method and decisions they feed are in [`E-backend-slot-runbook-d.md`](E-backend-slot-runbook-d.md)
(M1–M17, OD1–OD11). Results only here.

**M1 — every compose invocation (2026-12-02).** 71 in the product (`scripts/` 48, `oliva` 15, `ci.yml`
8) and 82 in Oliva's suites. The product's, by what the helper must do with them:

| Group | What it is | Where | Count | With the layer |
|---|---|---|---|---|
| A. Stack definitions | a hand-written list of files, i.e. the 34 lines of PF2 grouped by call | `deploy.sh:26`, `down.sh:20`, `deploy-staging.sh:31`, `:62` (`PROD_CONFIG`), `down-staging.sh:23`, `verify.sh:134`, `:139`, `:223`, `:229`, `:236`, `:244`, `env.sh:340/342`, `conformance.sh:97` (`app_dc`), `oliva:99`, `ci.yml:289`, `:337` | 17 calls | **the helper**, per stack |
| B. Implicit dev stack | a bare `docker compose`: Compose's default files (base + override) | `verify.sh:97–335` (15: `be`, env/queue/realtime/card/build/bind guards, `up`, health, port, migrate, mercure), `oliva:97–228` (9: card guard, `ps`, migrate, migrations, build inputs, UID, bind and queue guards), `ci.yml:99–162` (6: the smoke stack) | 30 | **must see the layer in dev**: through the helper, or through whatever OD2 makes a bare call load |
| C. Hermetic harness | `./oliva conformance`'s own compose, isolated on purpose | `conformance.sh:98` (`dc`), `:309`, `:210` (the shipped-trust probe, `-p trust` on Oliva's files) | 3 | **never the layer**; `:210` is a question: it reads the gateway trust *Oliva ships*; if the layer may modify the gateway (OD3), the trust the app *runs* can differ: decide in OD3 |
| D. Text for people | commands printed in advice, errors and the app's README template | `backend-guard.sh:93`, `templates/README.md.tpl:11–27`, `init.sh:86`, `:260–261`, `:291`, `verify.sh:202`, `:280`, `env.sh:262–333`, `conformance.sh:185`, `oliva:122–191` | ~21 | **stay valid only if a bare `docker compose` loads the layer**: a wrapper (OD2) would turn every one of them, and every app's README, into wrong advice |

Oliva's suites: 82 calls in 9 files (`custom-guards` 34, `bind-mounts` 19, `verify-slot` 14,
`gateway-upstreams` 6, `-live` 5, four with 1), 18 with an explicit list. They build the stacks
they assert on; in step 1 each either calls the helper (when it means "the stack the product
uses") or keeps its list on purpose, commented.

**What M1 already says about OD2:** group D is the cost a wrapper would carry (about 21 printed
commands plus the README every app is born with), on top of habits and IDE integrations. Group B
shows that the helper alone does not cover dev: 30 calls rely on Compose's own discovery today.

**M2 — loading the layer in dev (2026-12-02, Compose 2.26.0).** A scratch copy of 1.13.1, a layer
that adds `pdf` and sets `MAILER_DSN` on `backend` (finanzas-ong's two needs), measured with
`docker compose config`:

| Option | Adds a service | Modifies `backend` | Layer file missing | Other |
|---|---|---|---|---|
| (a) `COMPOSE_FILE=base:override:layer` in `.env` | ✅ | ✅ | ❌ hard error (`no such file`) | ✅ a script passing `-f` ignores it (no leak into prod); ⚠ a `COMPOSE_FILE` exported in the shell wins over `.env` and drops the layer silently (X30's class); ⚠ `.env` is per machine and gitignored: an `.env` without the line loads no layer, silently, unless a guard says so |
| (b) `include:` in the override | ✅ | ❌ `services.backend conflicts with imported resource` (2.26–2.40; accepted from v5 with different precedence: M13) | ❌ error (`include` has no `required:` key; see M13) | adding only |
| (b′) an Oliva `compose.yaml` with `include: - path: [base, override, layer]` | ✅ | ✅ (merged inside the include; the override's dev values kept) | ❌ error | ⚠ Compose warns **twice on every command** ("Found multiple config files") while `docker-compose.yml` also exists; silencing it means renaming Oliva's base (cheap for the tools once the helper exists, not for people's habits and docs) |
| (c) a wrapper (`./oliva compose`) | ✅ | ✅ | the wrapper decides | the cost is group D of M1 (~21 printed commands and every app's README turned into wrong advice), habits, IDE integrations |

**An empty layer is valid** (empty, comments only, or `services: {}`): `init` can always write one
(commented, explaining itself), and a missing layer becomes a guard error with its fix, whatever the
option.

**Reading for OD2 (to decide with the maintainer):** (b) is out (cannot modify). (a) and (b′) both
work; (a) is invisible to people (a bare `docker compose` keeps meaning "my dev stack") but depends on
a per-machine line, so it needs `env init` to manage it and `env check`/`doctor` to error when the
resolved files lack the layer or the shell overrides it. (b′) is tracked in git (no per-machine
state) but noisy until Oliva's base is renamed. (c) is the most controlled and the most expensive for
people. M13 (the runner's Compose and the shell/`.env` interplay) completes this.

**M3 — merge semantics with the layer last (2026-12-02, Compose 2.26.0, production stack).** One key
at a time on `backend` or `gateway`, resolved `config` before and after:

| Key | What a later file does | Risk if the layer may modify Oliva's services |
|---|---|---|
| `environment` | **merged, and a later value wins**: `APP_ENV: dev` in the layer turned production's `APP_ENV=prod` into `dev` | **high**: flips Oliva's invariants (environment, trusted proxies, Mercure URL) silently; needs a protected-keys list or an announcement per variable |
| `env_file` | inlined into `environment` by `config` (not visible as a key) | the existing leak check sees the result (a secret reaching the gateway is still caught) |
| `volumes` | **merged by target**: a new target is added next to Oliva's mounts, the same target replaces Oliva's mount (measured on every version, M13) | medium: `bind_guard` sees it; a mount over an image path in production is the app's choice, announced |
| `ports` | **appended**: the gateway published `80` and `8080` | **high on shared infra**: re-publishes what `shared-infra.yml` removed with `!override []` |
| `depends_on` | merged | low |
| `networks` | merged (`default` added next to `app_network`) | medium: a service can join networks it should not (`proxy_net`) |
| `command`, `user`, `image` | **replaced** | **high for `image`**: the layer can swap Oliva's backend image for any image; the gate tests what resolves, but the slot state (`default`) would be a lie |
| `healthcheck`, `labels` | merged per field | low (a healthcheck can be weakened: medium for `backend`) |
| `profiles: [never]` | **removes the service from the stack** | **high**: the layer can switch off Oliva's services (`backend` disappeared): the "absent" state of the epic, undeclared |
| `!reset` | works (`ports: !reset []` emptied them) | the layer can undo any of Oliva's settings |
| `!override` | works (`environment: !override` dropped `prod.yml`'s `APP_ENV=prod`; the `env_file` value surfaced) | same |

**Reading for OD3 (to decide with the maintainer):** adding services is safe; modifying is not
uniform. Low-risk keys (`environment` of the app's own variables, `volumes`, `depends_on`, `labels`)
cover what the apps do today (finanzas-ong's `MAILER_DSN`, viri-engine's mount). The high-risk ones
(`image`, `profiles`, `ports`, `!reset`/`!override`, Oliva's own variables such as `APP_ENV`) change
what a slot *is* or break isolation: they would be refused, or exist only as a declaration (an
"absent" backend belongs to a later phase). The protected set must come from M4 (what the guards
already see) and an inventory of the variables Oliva owns per service.

**M13 — environment interplay, local part (2026-12-02).** Precedence measured: `-p`/`-f` on the command
line > the shell's `COMPOSE_*` > `.env`'s `COMPOSE_*` > Compose's defaults (the directory name, base +
override). Concretely: `COMPOSE_PROJECT_NAME` in `.env` names a bare stack, `-p` beats it, the shell
beats `.env`; `COMPOSE_FILE` in the shell beats `.env` (M2: drops the layer silently). This is X30's
mechanism in general: **any `COMPOSE_*` in the shell changes what a bare call resolves**, so the
helper must pass everything explicitly (files, project, profiles where it matters) and `doctor` should
name a `COMPOSE_*` exported in the shell. A flag beats `.env` the same way: `--profile x` **replaces** the
profiles of `.env`'s `COMPOSE_PROFILES`, it does not add to them.

**M13 — the runner, and Compose as a variable of the design (2026-12-02).** A throwaway branch ran
`tests/compose-semantics-probe.sh` (static, `docker compose config` only) through `workflow_dispatch`, on
the runner's own Compose and on downloaded releases. The runner: Ubuntu 26.04.1, Docker 29.4.2,
containerd snapshotter, **Compose v5.1.3**; the latest release is **v5.8.1**; the maintainer's machine
runs **2.26.0** (April 2024). The runner exports `COMPOSE_PROJECT_NAME=oliva-ci` (`ci.yml`'s workflow
`env`), so every bare call there names `oliva-ci`. The precedence of M13 (local) and the key table of M3
are **the same on every version measured** (2.26.0, 2.27.0, 2.29.0, 2.30.0, 2.32.0, 2.35.0, 2.38.0,
2.40.0, 5.0.0, 5.1.3, 5.8.1). Loading the layer is **not**:

| Case | 2.26 – 2.40 | 5.0.0 – 5.8.1 | Reading |
|---|---|---|---|
| (b) `include:` in the override, the layer modifies `backend` | error (`conflicts with imported resource`) | **accepted** | works only from v5, and see the next two rows |
| (b) same key set by the override and by the included layer | error | **the override wins** | the opposite of `-f`, where the layer (last) wins |
| (b) `ports: !reset []` in the included layer | error | **silently ignored** (the port stays) | dev would resolve differently from production |
| (b′) one `include:` entry with a path list `[base, override, layer]` | same result as `-f` in that order, `!reset` included | same | **stable across every version** |
| (b′) called from a subdirectory (`backend/`) | finds `compose.yaml` upward, layer loaded, `.env` interpolated, `.env` project name honoured | same | **stable** |
| (a) `COMPOSE_FILE` in `.env`, called from a subdirectory, relative paths | 2.26: error (`stat backend/docker-compose.yml`) | — | loud on 2.26 |
| (a) same, relative or absolute paths | 2.40: **base + override only, no error** | **base + override only, no error** | **silent**: a `docker compose up` from `backend/` recreates the backend without the layer's changes |
| (a) `COMPOSE_FILE` naming a missing file | error | error (v5.8.1 names the variable) | loud |
| An `include` entry with a missing file | error (there is no `required:` for `include`: M2's "no effect in 2.26" was a key Compose does not have) | error | loud |
| `Found multiple config files` warning, `compose.yaml` next to `docker-compose.yml` | 4 lines per command up to 2.27, 2 from 2.29 | 2 | noise until the base is renamed |

Why (a) goes silent in a subdirectory: Compose reads `COMPOSE_FILE` from the `.env` of the directory it
is called from, before it discovers the project; from `backend/` there is none, so it falls back to
discovery (base + override, found upward). `.env`'s `COMPOSE_PROJECT_NAME` and `COMPOSE_PROFILES` are
read after discovery and are honoured from a subdirectory on every version: today's Oliva is not
affected, only an option that puts the file list in `.env`.

**What this changes:**
- **OD2:** (b) is out on every version, now for a stronger reason than M2's: where it works (v5) it
  resolves differently from the `-f` lists the deploys use. (a) carries a silent failure on current
  Compose that no guard in a script can see (the developer's own `docker compose` in a subdirectory).
  **(b′) is the only option measured to behave the same on every version and from every directory**;
  its cost is unchanged (the warning, i.e. renaming Oliva's base, and with it every printed command).
- **A minimum Compose version is part of the design** (new, see OD11 in the runbook). README asks for
  2.24+ and nothing checks it; CI tests only the runner's Compose (v5) while a host may run 2.x. The
  layer must rely only on behaviour that is the same from the minimum to the latest, and that set must
  be tested on both ends.
- **Group D of M1, completed:** besides the dev advice, **13 printed stack commands** name the files by
  hand (`agent-guide.md` 9, `README.md` 2, `concepts.md` 1, `image-gate.sh` 1). With any option they
  would deploy production **without** the layer: they must come from the helper (e.g. a command that
  prints the stack's list) or be rewritten in step 7.

**M5 — dev-only services (2026-12-02, Compose 2.26.0).** A layer with `mailpit` behind a `dev` profile and
finanzas-ong's `MAILER_DSN` on `backend`, resolved as production (no profile) and as dev (`--profile dev`):

| Case | Production (no profile) | Reading |
|---|---|---|
| the service behind `profiles: [dev]` | not in the stack; not built by `build` | the profile keeps the service out |
| the **modification** in the same layer (`MAILER_DSN: smtp://mailpit:1025` on `backend`) | **applied**: production's backend points at a host that does not exist | **silent**: a profile gates services, never a change to another service |
| `backend` `depends_on: [mailpit]` (short form) | **error, whole project invalid** (`depends on undefined service`) | loud, but it breaks production for a dev convenience |
| `depends_on: {mailpit: {required: false}}` | valid, the dependency drops out | works, and nobody writes it unprompted |
| `down --profile '*'` (the scripts) | removes it | as with Oliva's profiled services |

The `develop:` key is about file watching, not about stacks: not an option. **Reading for OD1:** a
single all-stacks layer cannot carry finanzas-ong's dev setup (a service plus a change to Oliva's
`backend`) without leaking the change into production silently, and its profile would be one more
per-machine line (`COMPOSE_PROFILES` on every developer's `.env`, never on a host's). A **dev-only
layer file**, loaded by the dev stack only (the helper and whatever OD2 picks), expresses both. This
supports the leaning of OD1 (all stacks + dev).

**M17 — the price of (b′): renaming Oliva's base (2026-12-02).** Static cases in
`tests/compose-semantics-probe.sh` (run on 2.26.0, 2.30.0, 2.40.0, 5.0.0, 5.1.3, 5.8.1: identical), the
sync on a throwaway git pair (Oliva's real base and override, a plain `git merge --no-ff` as `sync.sh
start` does), containers with busybox on 2.26.

*References.* The two names appear 94 times in 37 product files (64 + 30) and 125 times in 35 project
files. The product's scripts and CI are mostly the hand-written lists the helper replaces anyway (step 1);
what is left is docs (`agent-guide.md` 12, `UPGRADING.md` 10, `concepts.md` 3, `actualizaciones.md` 2),
comments in the backend's scripts and Dockerfile, `owned-paths.txt`, `.env.example`, `.dockerignore`.

*Keeping the old names is not an option, for correctness, not noise.* Compose loads, next to the main
file it picks, **any override with a supported name, by itself**. With `compose.yaml` added next to
`docker-compose.yml` + `docker-compose.override.yml`, the override is loaded twice: inside the include
and again on top of it, after the layer. Measured: a key the layer sets resolves to the **override's**
value on a bare call and to the **layer's** with the helper's `-f` list (the only sign is the generic
"multiple config files" warning). So both of Oliva's files must take names Compose does not discover
(`compose.yaml`, `compose.yml`, `docker-compose.yaml`, `docker-compose.yml` and their `.override.`
forms are the discovered ones; e.g. `compose.base.yml` and `compose.dev.yml` are not).

*Discovery next to `compose.yaml`* (every version):

| Case | Bare call resolves | Reading |
|---|---|---|
| a `docker-compose.override.yml` left behind (e.g. a conflict resolved by keeping it) | **loaded, no warning** | a hidden fifth file, in dev only: a guard must name it after the migration |
| a `compose.override.yaml` | loaded **last**: beats the included layer on the same key, `!reset` works, also from `backend/` | Compose's own optional dev file, with `-f` semantics |
| `-f compose.yaml` (or any `-f`) | no override discovered | the helper's calls never see a stray override |
| both override names | `compose.override.yaml` used, the other **dropped** (two warning lines) | silent loss of the old one's content |

This gives OD1/OD2 a variant to weigh, **(b″)**: Oliva's `compose.yaml` includes `[base, Oliva's dev
file, the app's layer]`, and the app's **dev-only** layer is Compose's own `compose.override.yaml`,
optional (missing = nothing, as Compose already treats it), discovered by every bare call from any
directory, added by the helper to the dev list only when it exists. Nothing per machine, no wrapper.

*The sync of the rename* (fork with or without edits in the override; Oliva renaming it):

| Fork's override | Oliva: pure rename (`git mv`) | Oliva: rename + rewrite (content below git's similarity threshold) |
|---|---|---|
| untouched | clean | clean |
| edited (finanzas-ong's `mailpit` block) | **clean merge, the app's edits moved silently into Oliva's renamed file** (rename detection carries them) | conflict `modify/delete`, the old file left in the tree; kept, it is the hidden fifth file above |

Which row a fork lands in depends on git's similarity heuristic, not on a rule. **Reading for OD6 / M9:**
the migration cannot rely on what the merge does: `sync.sh` must look at the app's override **before**
merging (the diff against Oliva's override at the app's version, as M9 frames it) and extract the edits or
stop, so both columns end the same way.

*Switching between a bare call and the helper* (busybox, 2.26): `up -d` with `-f base -f dev -f app`,
then a bare `up -d` through `compose.yaml`, then the helper again: **no container recreated**
(`Running` each time, same IDs), `ps` and `down` from either side see and remove the other's
containers; the `config_files` label keeps the list of the first `up`. Not run on the runner's v5.

*Habits.* A hand-typed `-f docker-compose.yml` after the rename fails loudly (`no such file`). The 13
printed stack commands (M13) have to change in any case.

**M4 — what today's guards see in a layer (2026-12-02, 2.26).** A scratch clone with the shared-infra
production stack + `app.yml` (step 1's helper emulated by appending `-f app.yml`; for the deploys, the
same line patched into the clone's `deploy.sh`). Static: `env_check quiet`, `queue_guard`,
`realtime_guard`, `build_guard`, `bind_guard`, one case at a time. Live: a real `SKIP_PULL=1
./scripts/deploy.sh` in the shared-infra simulation, for the four cases where *where* it stops matters.

| Case (in the layer) | Today's guards | Live deploy | Reading |
|---|---|---|---|
| empty (`services: {}`) | all green, silent | — | an empty layer costs nothing |
| adds `pdf` on `app_network` | all green, **nothing announces it** | green; `pdf` running, resolvable from the backend | the positive case works with the helper alone; QD7's announcement is new |
| `MAILER_DSN` on `backend` | silent | — | allowed by any reading of OD3; announced per QD7 |
| `APP_ENV: dev` on `backend` | silent | **stopped by the image gate before `down`**, old stack serving; the reason given is `GET /health answered 200 but text/html` | caught by luck of a side effect: nothing names the layer or `APP_ENV` |
| a bind mount whose source is missing | **`bind_guard`** names it | — | covered |
| `env_file: [.env]` on the gateway | **`env check`**: "a service receives a secret it has no use for" | — | covered (Oliva's services only: M16) |
| `container_name: pdf` | silent | — | isolation: global to the daemon, collides with the next app that does it |
| `build:` + a fixed `image: pdf:1.0` | silent | — | a global tag (X25's class), and see the `image` row below |
| `ports: ["8080:80"]` on `pdf`, shared infra | silent | — | a host port next to the edge proxy, unseen |
| `ports: ["80:80"]` on the gateway, shared infra | silent | not run | re-publishes what `shared-infra.yml` removes; on a real host the edge holds `:80` and `up` would fail **after** `down` (not measured: no edge here) |
| `pdf` with no `networks:` (Compose's `default`) | silent | — | reachability is M8 |
| `network_mode: host` | silent | — | out of the app's network entirely |
| a profile-gated `pdf` | silent | — | consistent with Oliva's own profiles |
| `MAILER_DSN: smtp://mailpit:1025` (a dev-only host, M5) | silent | — | M5's silent case is not seen either |
| `image: alpine:3.20` on `backend` | silent | **green**. Compose did not swap the image: `backend` keeps its `build:`, so the build **was tagged `alpine:3.20`**, overwriting that tag for the whole host (every later `docker run alpine:3.20` got the backend; the tag was restored by a pull). The slot still says `default` | **the worst case found**: silent, global, and outside the app. `image:` on a service that builds is a name, not a choice of image |
| `profiles: [never]` on `backend` | **every guard returns 0**; `env check` prints "could not resolve the configuration … not checked" | stopped at `build` before `down`, old stack serving, with "the build failed" | caught, but by accident and with a misleading reason; see below |
| `networks: [app_network, proxy_net]` on `pdf` | silent | — | joins the edge network of every app on the host |
| a named volume with `name: pdfdata` | silent | — | global volume (isolation rule of the guide) |

*A finding that predates the layer:* every guard returns 0 when Compose cannot resolve the stack (an
invalid project, or broken YAML): `env-check.sh:212` says "not checked" and returns 0, the others print
nothing. Deploys stop later at `build`, before `down`, saying "the build failed". With a layer, an
invalid layer must stop first and name the file (runbook step 2's 💥); the guards' "0 on unresolvable"
should become an error everywhere the stack is the one about to run.

**Reading for OD3/OD7/QD7:** of 18 cases, today's guards catch 2 (the missing mount, the gateway
leak), the image gate catches 1 by a side effect, the build step 1 by accident. Silent: every isolation
key (`container_name`, a volume's or network's `name:`, `network_mode`, published ports, `proxy_net`),
every modification QD7 wants announced, and `image:` on a building service, which **renames a host-wide
tag**. The new checks are static (all read the resolved `config`): a forbidden-key list for isolation, a
rule for `image:` (only `${COMPOSE_PROJECT_NAME}-…` names, see M6), per-key announcements of
modifications to Oliva's services, and an unresolvable stack as an error that names the files. Not run:
the guards on the runner's v5 (the runbook asks for it; their parsing of `config` is the risk).

**M6 — images the app builds (2026-12-02, 2.26, static).** A layer service `pdf` with `build: ./pdf`:

| Stack | No `image:` | `image: ${COMPOSE_PROJECT_NAME}-pdf:dev` | Oliva's backend, for comparison |
|---|---|---|---|
| dev (directory `app`) | Compose's default `app-pdf` (`:latest`) | `app-pdf:dev` | `app-backend:dev` |
| dev in CI (`oliva-ci`) | `oliva-ci-pdf` | `oliva-ci-pdf:dev` | `oliva-ci-backend:dev` |
| prod (`-p app`) | `app-pdf` | `app-pdf:dev` | `app-backend:prod` |
| prod in CI (`oliva-ci`) | `oliva-ci-pdf` | `oliva-ci-pdf:dev` | `oliva-ci-backend:prod` |
| staging (`-p app-staging`) | `app-staging-pdf` | `app-staging-pdf:dev` | `app-staging-backend:staging` |

Oliva separates its stacks by a tag **written in each overlay** (`:dev`, `:prod`, `:staging`). A single
all-stacks layer has no such place: without `image:` the dev and production builds of the same project
share `<project>-pdf:latest` (CI builds both under `oliva-ci`; the maintainer's tests do too), and with
`image:` the tag is the same in every stack. **Reading for OD4:** the layer needs the stack as a
variable (the helper exporting e.g. `OLIVA_STACK`, interpolated as `${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK}`),
or the helper/guard requires that form; any other `image:` on a building service is M4's host-wide
rename. Which guards need to know: `build_guard` and the image cleanup in tests (by name prefix, as
today). The gate does not apply to arbitrary services (OD4's leaning stands).

**M7 — staging (2026-12-02, 2.26, static: what each service resolves is what its container gets).**
The staging stack (`-p app-staging`, four overlays) and production (`-p app`, three) from **one
checkout**, as on a host: `.env` holds production's values, `.env.staging` staging's
(`PDF_API_URL`, `MAILER_DSN` with different values in each). Today `deploy-staging.sh` passes no
`--env-file`: every `${…}` in a compose file is interpolated from `.env` (production's), and
`.env.staging` reaches only the backend-image services, as their last `env_file`.

| Case | Staging gets | Production gets | Reading |
|---|---|---|---|
| no layer: `backend`'s `MAILER_DSN` from the env files | staging's | production's | today's mechanism works for Oliva's services |
| layer `pdf`: `environment: {PDF_API_URL: "${PDF_API_URL}"}` | **production's** | production's | interpolation reads `.env` only |
| layer `pdf`: `env_file: [.env]` | **production's** | production's | same |
| layer `pdf`: `${STAGING_PDF_API_URL:-${PDF_API_URL}}` (X26's shape) | **production's** (unset `STAGING_` falls back) | production's | X26's rule needs a default that is not production's; an app's service has no "Oliva service" to fall back to |
| layer `pdf`: `env_file: [.env, .env.staging]` | staging's | **staging's** (`.env.staging` exists on the host, same checkout) | **production pointing at staging**, silently |
| same, on a machine with no `.env.staging` | error (`env file … not found`) | error | loud; `required: false` (Compose 2.24+) makes production pass, staging still requires its file (Oliva's overlay does) |
| layer modifies `backend`: `MAILER_DSN: "smtp://…"` literal | the layer's | the layer's | `environment:` beats every `env_file`: `.env.staging` can no longer override it |
| layer modifies `backend`: `MAILER_DSN: "${MAILER_DSN}"` | **production's**, although `.env.staging` sets it | production's | **a regression the layer introduces in Oliva's own service**: staging's backend silently uses production's value |

Two mechanisms measured that fix the interpolation cases:

| Mechanism | Result | Cost |
|---|---|---|
| the helper exports the stack (`OLIVA_STACK`, M6) and the layer writes `env_file: [{path: .env}, {path: ".env.${OLIVA_STACK}", required: false}]` | staging's in staging, production's in production | a tool or a person not going through the helper: with `${OLIVA_STACK:-dev}` staging falls back to `.env` **silently**; with `${OLIVA_STACK:?…}` it errors loudly, but so does a developer's bare `docker compose` (nothing sets it in dev) |
| staging's stack interpolates from `--env-file .env --env-file .env.staging` (the helper adds it) | the interpolated `pdf` and `backend` cases resolve to staging's values; Oliva's own staging stack with no layer: **byte-identical `config`** with and without it | `COMPOSE_PROFILES` in `.env.staging` then applies to staging (measured: a `queues` there added the worker to staging only): a new capability (staging's own profiles) and a change of meaning to decide, not to discover |

**Reading for OD8 and OD1:** with today's loading, no form of an app service in a single layer gets
staging's values except one that hands staging's values to production as well. The interpolation route
(`--env-file … .env.staging` in the staging stack, added by the helper) fixes the interpolated cases with
no change to Oliva's own resolution and keeps the layer one file; literal values in the layer stay the
same in both stacks (announced, per QD7). A staging layer file stays possible for per-stack *structure*
(a service only in staging), which no case here needed. Not run: a live staging deploy (the resolved
`config` is what the containers receive).

**M8 — networks per topology (2026-12-02, 2.26, real calls).** A layer service `pdf` (busybox
`httpd` answering `pdf-ok`), Oliva's production images, `up --wait backend gateway pdf`; standalone
(`-p n8s`, base + prod, Oliva's `database`) and shared infra (`-p n8h`, + `shared-infra.yml`, an external
`postgres` on `data_net`, a busybox on `proxy_net` standing for the edge). Every row below is a real call.

| `pdf`'s `networks:` | Topology | backend→pdf | gateway→pdf | pdf→database | edge→pdf |
|---|---|---|---|---|---|
| `[app_network]` | standalone | ✅ | ✅ | ✅ (`database`) | — |
| none (Compose's `default`) | standalone | ❌ `Could not resolve host` | ❌ | ❌ | — |
| `[app_network]` | shared | ✅ | ✅ | ❌ (`postgres` is on `data_net`) | ❌ |
| none | shared | ❌ | ❌ | ❌ | ❌ |
| `[app_network, data_net]` | shared | ✅ | ✅ | ✅ (`postgres`) | ❌ |
| `[app_network, proxy_net]` | shared | ✅ | ✅ | ❌ | ✅ |

- **No `networks:` = unreachable, and `up --wait` is green** (a `<project>_default` network is created
  for it alone). The first call fails at runtime, nowhere near the deploy.
- **One layer cannot describe both topologies for a service that needs the database:** without a
  declaration, `data_net` makes the standalone project invalid (`refers to undefined network`); declared
  `external`, the standalone `config` passes and `up` fails on a host with no `data_net`. Oliva solves this
  for its own services with `shared-infra.yml`; the layer has no equivalent.
- **`proxy_net` is shared by every app on the host, and Compose registers the service name as an alias
  there** (`["n8h-pdf-1","pdf"]`). Two apps with a `pdf` on `proxy_net` (`-p n8a`, `-p n8b`): ten
  requests from the edge to `http://pdf/` were answered **6 by one app and 4 by the other**. This is
  the DNS collision that split the networks (`infra-shared-topology`), open again to any layer service.

**Reading for OD7:** `app_network` must be the default (written by `init`'s template, or attached by a
rule) and a layer service with no network on it an error before `down`; joining `data_net` has to be
topology-aware (Oliva providing it, as it does for its own services, rather than the app writing it);
`proxy_net` in a layer refused (or allowed only with an alias derived from `${COMPOSE_PROJECT_NAME}`,
as Oliva does for `<app>-gateway`, a decision for OD7). Not run: the same on the runner's v5.

**M10 — custom backends (2026-12-02, 2.26, static).** A custom app born from `release` (1.13.1, `./oliva
init "M Ten" --backend=custom`). Reference **R**: base + the override `init` rewrote. Oliva's override
**O** taken from `release` (a first run read it from the born app's `HEAD`, which `init` had already
rewritten: R was compared with itself and came out identical; caught by line counts, then guarded by a
check that O and R differ). Resolved `config` with every profile, `jq -S`, compared whole. The comparator
was checked both ways before reading any result: R vs O **different**; one mount target renamed in the
split **different, on exactly that line** (a first 💥 that deleted lines broke the YAML and differed for
the wrong reason; replaced).

| Design | Result |
|---|---|
| **(S) split**: Oliva's override without the five backend-image services (**NB**, 89 lines) + those blocks in a default-only Oliva file (**DB**, 257 lines) loaded by the helper for `backend=default` only; a custom app's layer holds `init`'s template (33 lines) | custom: **identical to R**; default (NB + DB): **identical to O** |
| **(L) cancel**: Oliva's whole override + a layer with `!reset` of `user`, `volumes`, `environment`, `tty`, `depends_on` | **different**: resetting `scheduler`'s `depends_on` also drops `migrate`, which comes from the base. Cancelling exactly what the override adds means restating Oliva's base inside the app's layer |
| 💥 Oliva's next version adds `working_dir`, `cap_add` and an environment variable to the default backend's dev block | (S) custom: **still identical to R**; (S) default: gets all three. (L) custom: **`working_dir` and `cap_add` leak in silently** (the variable did not, only because `environment` was reset) |
| 💥 the helper loads DB in a custom app by mistake | `bind_guard` errors (rc 1): `backend/.env`, `backend/src`… do not exist. With those directories present (a backend that happens to use `src/`), still caught, by the four FrankenPHP files on `backend` only: `migrate`, `worker`, `scheduler` would get Symfony's mounts silently. The choice of file by slot needs its own test |

**Reading for OD5:** OD5's leaning holds, now measured: the default backend's dev blocks move to an
Oliva file the helper loads only for `backend=default`; `init --backend=custom` writes its template into
the app's layer instead of rewriting an Oliva file. Cancelling from the layer is out: it needs Oliva's
internals and leaks every key Oliva adds later.

**M11 — CI (2026-12-02; `ci.yml` read job by job, the risky steps measured locally with buildx 0.26.1
and Compose 2.26).**

| Job | Builds/starts a stack how | With a layer |
|---|---|---|
| `tests` | `bake-action` with **fixed** `files:` (base + override) and **fixed** `targets:` (backend, frontend, gateway, realtime); then a bare `up --wait --no-build` | the layer's built services are never built; `up --no-build` then tries to **pull** `oliva-ci-pdf:dev` and fails (`No such image`): loud, misleading. Needs: the files from the helper (a step writing them to an output, since an action cannot call a shell function) and no fixed target list |
| `tests`, `up --wait` | bare call | with (b′) it loads the layer by itself. **A service with no healthcheck in a restart loop passes `--wait` as `Healthy`, rc 0** (below) |
| `prod-config`, `env-contract` | hand-written lists (`ci.yml:289`, `:337`), `env check` and `env check --prod` (`env.sh`'s lists) | the helper; `env check` has M16's gaps |
| `conformance` | hermetic, Oliva's backend images only | unchanged (M1 group C) |
| `custom-backend` | a born custom app (`tests/custom-backend/ci.sh`) | the natural place for a born app **with a layer service**: built, started, reached from the backend |
| `lint` (hadolint) | a fixed matrix of Oliva's Dockerfiles | an app's own Dockerfiles are not linted: the app's workflow, or a decision for OD9 |
| `image-scan` (Trivy) | Oliva's base images (`deps.sh`) | the layer's images are not scanned: same |

*bake and (b′):* `docker buildx bake --print` resolves `-f compose.yaml` with an `include` path list, its
own discovery (no `-f`), and the helper's `-f` list identically: every service with `build:`, the layer's
included, with the `image:` names as tags. With explicit targets, only those (today's CI shape drops the
layer). Not run: the runner's buildx (v0.39.1).

*`up --wait` and services without a healthcheck* (the deploys use `--wait` too):

| Layer service | `up --wait` |
|---|---|
| exits 1 at once, no restart policy | **red**: `container … exited (1)` |
| exits 1 at once, `restart: unless-stopped` (a restart loop), no healthcheck | **green**: `Healthy`, rc 0 |
| the same loop **with** a healthcheck | **red**: `is unhealthy`, rc 1 |
| control: a healthy long-running service, no healthcheck | green |

So without a healthcheck, `--wait` cannot tell a running service from a crash-looping one. **Reading for
OD4/OD9:** a layer service must declare a healthcheck (or be refused/announced before `down`); CI's job
builds from the helper's files with every build target, starts the stack with the layer, and is red on a
layer service that is unhealthy. *Found on the way, outside the layer:* Oliva's own `frontend` has no
healthcheck in production (neither in compose nor in its image), so a crash-looping frontend would
leave a deploy green: same mechanism, inferred, not run on the frontend itself. For the friction log.

**M9 — the override turning Oliva's (2026-12-02, 2.26).** Three parts: an extraction prototype on
copies of the real apps at their own versions; a synthetic 1.14.0 with the layout the measurements point
to; the real `sync.sh start` of three model apps into it. Nothing real touched: copies are clones under the
session's scratch directory, named `copy-*`, `*-model`.

*The extractor* (prototype, scratch): resolves `config` of base + Oliva's override **at the app's
version** and of base + the app's override, diffs them per service and key, emits what was added or
changed as a layer, reports what was **removed** as not placeable (a layer can only add or replace), and
proves itself: `config(base + Oliva's override + layer)` equals the app's, whole, on two views (the files
with an empty environment, and resolved with the app's example `.env`), normalized only for
representation (`environment` list↔map, `volumes` order). Two runs were wrong before the right one, and
both are part of the result:
- `config --no-interpolate` fails schema validation on Oliva ≥1.11.0 files (`stop_grace_period:
  ${WORKER_STOP_GRACE_PERIOD:-10s}` is not a duration until interpolated); no flag skips it on 2.26.
  Interpolating with the real `.env` would write its values (secrets) into a tracked layer. v2 interpolates
  in a copy with **empty** env files and `env -i`: Oliva's own `${…}` resolve to their defaults on both
  sides and cancel out. An app edit that carries `${…}` cannot be moved faithfully (its default would be
  resolved away): reported, not extracted.
- Every 💥 was first run with an edit that did not apply (the synthetic edit's text did not match the file;
  caught by an empty `git diff --stat`), and one negative control compared two empty outputs; each control
  now checks that its break changed something and that both sides resolve to services.

| Case | Result |
|---|---|
| finanzas-ong (1.5.1): `mailpit` + `MAILER_DSN` on `backend` and `scheduler` | layer of 3 services; both proofs identical |
| viri-engine (1.10.0): a short-syntax mount on `backend` | layer of 1 mount (long form, `create_host_path: true` as Compose reads the short one); identical |
| crypto-pulse (1.5.1): no edits | empty layer `{}`; identical |
| models at 1.13.1 with the same edits re-applied | the extracted layer **equals the real app's**, all three |
| 💥 a layer missing scheduler's `MAILER_DSN` | both proofs DIFFERENT, on that line; exit 3 |
| 💥 the app removed one of Oliva's mounts | `LOST: services.migrate.volumes[/app/migrations]`, proofs DIFFERENT; exit ≠ 0 |
| the app changed one of Oliva's values (`APP_ENV: test` on `migrate`) | placed as a replacement, identical (a high-risk key per M3: OD3 decides whether the migration may carry it) |
| 💥 an edit with `${MAILER_DSN:-…}` | `LOST: … carries a variable, not extracted`; exit 2 |

*The synthetic 1.14.0* (a scratch branch on `release`): `compose.base.yml` (the base renamed),
`compose.dev.yml` (the override without the backend-image services), **`backend/compose.dev.yml`** (those
blocks), `compose.app.yml` (empty, the app's), `compose.yaml` including the four. Why `backend/`: a tracked
`compose.yaml` has a fixed include list and cannot pick M10's default-only file by slot; under `backend/`
the slot rule already decides it (Oliva's in a default app, synced; the app's in a custom one, never
written by a sync, where `init` would put its template). Measured: a file under `backend/` resolves
`./backend/src` and its `env_file` against the project directory, the same through `include` and `-f`;
an interpolated include path also works but is per-machine state again. Control: the synthetic layout with
no layer resolves like 1.13.1's base + override (10 services each), except the top-level `x-backend-build`
key, which `include` does not carry (no tool reads it from `config`; a later first run compared two failed
configs, caught by printing the service counts).

*The real sync into it* (`scripts/oliva/sync.sh start`, the models' own 1.13.1 script), **without** a
migration step:

| Model | Git | Where the app's edits end |
|---|---|---|
| finanzas | renames the override to `backend/compose.dev.yml` (72%), **content conflict** there | `mailpit` (not a backend service) and `MAILER_DSN` inside conflict markers in an Oliva file |
| viri | the same rename, **clean** | the fixtures mount **silently** in `backend/compose.dev.yml`; the bare `config` still has it, so nothing shows: the only signal is that file differing from Oliva's at that version (+2 lines) |
| crypto | clean | nothing to carry |

With the extraction run **before** the merge (layer committed as `compose.app.yml`, override reset): an
`add/add` conflict on `compose.app.yml` in all three, because the script running is the app's **old**
`sync.sh`, whose identity list (`lib.sh:33`, code, not data read from the ref like `slot-paths.txt`) does
not know the new file. **The sync that brings 1.14.0 is run by each app's previous `sync.sh`** (1.5.1 and
1.10.0 for the real ones): nothing 1.14.0 needs at merge time can live in the script.

*After the merge, from git history only* (prototype `migrate-post.sh`): the app's override from the
merge's first parent, Oliva's from the merge base, the extractor between them; Oliva's compose files
checked out from the ref; the layer written to `compose.app.yml`. On the three models as the plain sync
left them (conflicted, silently carried, clean): **all three end identical** (next paragraph), Oliva's four
files equal to the ref, no path left unmerged. Whatever git did no longer matters.

**M15 — the three apps, migrated (2026-12-02, 2.26).** On the models after `migrate-post.sh`: the bare
`docker compose` (through `compose.yaml`) resolves **identically** to each app before the sync (11/11,
10/10, 10/10 services, normalized as above; 💥 the finanzas layer without scheduler's `MAILER_DSN`:
DIFFERENT on that line). Live, finanzas: a bare `docker compose up -d --wait` on the new layout: every
service healthy (`mailpit` included), the backend has `MAILER_DSN=smtp://mailpit:1025` and reaches
`mailpit:8025` (200), `/health` through the gateway `{"status":"ok"}`. **Not run: `./oliva verify`**: the
tools find the repository root by `docker-compose.yml` (`lib.sh:19`) and refuse to run after the rename
(`env init` said "corré esto desde la raíz del repo"): loud, and step 1's work. The real apps were measured
at their own versions (extraction proofs), not synced (their syncs to 1.13.x carry unrelated changes).

*Found on the way, outside this phase:* **every default-backend app on 1.13.x has a `sync.sh start` that
dies silently after the merge** (X33). `slot_paths_custom` ends on a false `[[ … == custom ]]`, returns 1,
and `rows="$(slot_paths_custom)"` under `set -e` exits: rc 1, no message, no "merge LIMPIO", the identity
rule's restorations not amended into the merge commit, no next steps. Reproduced on a synthetic 1.13.2 with
one changed doc line: default app rc 1, custom app rc 0. `tests/sync-slot-rule.sh` misses it because
`sync_to` ignores the exit code. No app is on 1.13.x today; the first to get there hits it on its next
sync, and 1.14.0's own sync would.

**Reading for OD6:** the migration runs **after** the merge, from history (first parent and merge base),
in code the merge just brought (an upgrade action with a guard, or `sync.sh verify`/`doctor` running it),
never in the merge step; it extracts or stops naming every edit it cannot place (removals, variables,
keys OD3 forbids); the guard is "one of Oliva's compose files differs from Oliva's at this version", since
a silently carried edit leaves `config` unchanged. Also: the repository-root test, `backend-guard.sh:51`'s
advice to "reuse docker-compose.yml's x-backend-build" (an anchor cannot be referenced from another file:
`unknown anchor`), and the identity list read from the ref instead of from code.

**M16 — the secrets of the app's services (2026-12-02, 2.26).** A layer service `pdf` with
`PDF_API_KEY`, a row in the app's `env.manifest`, the production stack + the layer, `env_check quiet`:

| Case | Result | Reading |
|---|---|---|
| row `PDF_API_KEY pdf secret gen:hex32`, `changeme` in `.env` | error, "placeholder → ./oliva env init" | right, but for the wrong reason (next rows) |
| same, a good value | green; a warning that the row is not in `.env.example` | the existing manifest rule applies to the app's rows |
| `env init` with the row and no line anywhere | generates it ("generated (was missing)") | `init` already covers a layer service's secret |
| the row, `pdf` not in the stack | silent | absent = silent, as for Oliva's slots |
| `.env` good, the layer gives `pdf` `PDF_API_KEY: changeme` literally | **green**; `pdf` really runs with `changeme` | **false negative**: every value is read from the **backend's** resolved environment (`RES`, `env-check.sh:218`), which has `.env` whole; what the service gets is never read |
| the layer blanks the backend's copy, `pdf` has the good value | **error** "PDF_API_KEY is missing" | **false positive**, same cause |
| `pdf` gets `env_file: .env` (every one of Oliva's secrets) | **green** | the leak check covers frontend, gateway and realtime only (`env-check.sh:393`) |

**Reading for OD10:** the manifest and `env init` already work for the app's services; `env check` must
read each row from **the service its slot names** when that service is the app's, and treat any
service outside the slots of `docs/roadmap.md` as a non-owner for Oliva's secrets (a leak unless the app
declares it, a decision for OD10).

**M12 — cost (2026-12-02, 2.26, this machine).** Measured with a `docker` shim that logs every call
and its time; no helper exists yet, so its cost is bounded by what it would add: more files per
`config`, one more `-f` on the deploy's list, and a layer report (M14).

| What | Measured |
|---|---|
| `docker compose config -q`, 40 interleaved rounds, median (p90) | today base + override: **151 ms** (166); (b′) `compose.yaml` include, empty layer: **181** (195); include + finanzas's layer: **187** (198); the same four files as `-f`: **168** (185) |
| `./oliva doctor` (no stack running) | 1.8 s total; 8 `compose` calls, 3 of them `config` |
| `./oliva verify` (1.13.1 clone, warm build cache) | 66 s total; 20 `compose` calls, **11 `config`, 1.65 s**; `up --build --wait` alone 55 s |
| `deploy.sh`, shared infra simulated, warm cache, ×2 interleaved | without layer 26.1 / 14.6 s, 8 `config` 1.1 s; with a layer of 2 services + 1 modified on the `-f` list 15.8 / 15.8 s, 8 `config` 1.3–1.5 s |
| the M14 report (2 `config` + jq) | 390 ms per run |

Reading: include costs **~30 ms per `config`** (the `-f` list ~17 ms), about 0.35 s on `verify`'s
eleven calls (0.5% of 66 s) and 0.3 s on a deploy; the report adds 0.4 s where it runs. The deploy's
extra second with the layer is the two containers it starts, the app's own work, inside the noise of
two runs (26 s vs 15 s on the same command). Not measured: a cold build, the shared-infra stack on v5,
`doctor` with the stack up.

**M12b — the gaps, with the final code (2026-12-04, phase D step 9, 2.26.0, this machine idle).** Apps born at
v1.13.2 and from the branch (one more with the guide's PDF example in `compose.app.yml`), each on its own ports.

*Cold build* (`build --no-cache`, A B B A per stack; one 1.13.2 prod build lost to a DNS timeout on `ghcr.io` and
run again): dev 619 / 784 s (1.13.2) vs 701 / 655 s (final); prod 542 / 449 s vs 679 / 574 s. **The same build**:
4 images on both, the same step list (dev: 118 identical; prod: only which of `frontend`/`gateway` BuildKit names
on the shared `caddy:2.11.9` base), 202 / 194 vertices, no stage built twice (the PHP base step is one vertex
named for `backend` and `migrate` on both). The two adjacent prod builds sum 724 vs 734 s of step time; every
larger gap is a download step (`apt-get`, `composer install`, `yarn install`, PIE's image) and changes sign between
pairs. Phase D adds nothing to a cold build; network noise is ±150 s.

*`./oliva doctor` with the dev stack up*, 10 interleaved rounds after a warm-up, median (p90):

| Variant | Time | `docker` calls | `config` |
|---|---|---|---|
| 1.13.2 | 1.20 s (1.21) | 10 | 3 |
| final, empty `compose.app.yml` | 2.03 s (2.08) | 19 | 7 |
| final + `.env.staging` (C9: staging checked too) | 2.43 s (2.47) | 20 | 9 |
| final + the PDF layer | 2.07 s (2.11) | 19 | 7 |

Where the +0.83 s goes (per-step timestamps): `layer_guard` on an **empty** layer ~400 ms (four `config`, nothing
to say); `env` +160 ms (per-service and by-value checks, step 6; +375 ms more with staging); every dev
`docker compose` call +25 ms (the `include` of `compose.yaml`, M12 predicted ~30) × ~6 ≈ 150 ms; the Compose
version guard 73 ms; `compose-layout` 20 ms. Every output checked: no step killed, the layer line where there is
a layer, the staging block where `.env.staging` exists. **Decided (the maintainer, 2026-12-05): no short cut.**
Half the increase is a guard where it does not apply (method 5c). A short cut in `doctor` only (the layer file
holding nothing but comments and `services: {}`, no `compose.override.yml`: no `config`) would take `doctor` to
~1.6 s, but a wrong "empty" would hide a layer from `doctor` with no noise: 0.4 s once per session is not worth a
new place to be silently wrong. One code path for `doctor`, `verify` and the deploys. Revisit only with data, if
`doctor` grows enough to bother. Found on the way: X38 (a false "root files" alarm on every new app, since 1.11.0).

**M14 — what the tools say (2026-12-02, 2.26).** Today, with the layer appended to the deploy's `-f`
list (pdf with a healthcheck, mailpit, `MAILER_DSN`/`PDF_URL` on `backend`): the deploy succeeds and
**says nothing about it**; the two services appear only in the final `ps` table, the backend's
modification nowhere. The lines below are not invented: a prototype (`tests/phase-d/layer-report.sh`)
computes them from `config` with and without the layer, keys only (a value may be a secret).

```
>> layer (compose.app.yml, prod): 2 service(s) added, 1 of Oliva's modified
   + mailpit  axllent/mailpit:v1.27  networks: app_network  healthcheck (image)
   + pdf  busybox:1.36  networks: app_network  healthcheck
   ~ backend  environment: MAILER_DSN,PDF_URL
```

The 💥 layer (pdf on `proxy_net` only, `render` built with `image: alpine:3.20` and `env_file:
.env.staging`, `ports` added to `backend`):

```
   + pdf  busybox:1.36  networks: proxy_net  no healthcheck: up --wait cannot tell a crash loop (X31)
   + render  built here  networks: app_network  no healthcheck: up --wait cannot tell a crash loop (X31)
   ~ backend  ports
!! pdf: not on app_network: Oliva's services cannot reach it (OD7). Add  networks: [app_network]
   pdf joins proxy_net: shared by every app on this host; its name "pdf" is an alias there (OD7)
!! backend: the layer adds ports to Oliva's service; ports append and cannot be removed by Oliva (OD3)
!! render: builds with image: alpine:3.20: that tag is host-wide; name it "${COMPOSE_PROJECT_NAME}-render:${OLIVA_STACK}" (OD4)
!! bad.yml:10 mentions .env.staging: on shared infra the layer is in production's stack too (OD8)
```

An empty layer prints nothing (checked), the same layer prints the same lines on dev and prod. Two
things the prototype showed that the design must carry:
- **`env_file` is not in `config`'s output**: Compose inlines it into `environment` (2.26; also with
  `--no-normalize`). The first run of the 💥 missed the `.env.staging` rule silently; a rule about
  `env_file` has to read the layer's text, and a check of what a service receives has to read its
  `environment` (where `.env.staging`'s keys do appear: measured with a marker variable).
- **"Has a healthcheck" depends on the image being on the host**: mailpit's comes from its image;
  with the image removed the same layer reports "no healthcheck". The report runs after `build`/pull.

Draft placement, one line per fact (for OD10, to read with the maintainer):

| Tool | When | Says |
|---|---|---|
| `deploy*.sh` | after `build` and pull, **before `down`** | the block above; any `!!` aborts with the old stack serving |
| `deploy*.sh` | after `up --wait` | `   layer: pdf healthy, mailpit healthy` (a service with no healthcheck: `running, not checked`) |
| `verify` | step `layer`, dev and prod | PASS with the summary line; FAIL on any `!!`; SKIP when the layer is empty |
| `doctor` | one line | `layer  2 added (mailpit, pdf), backend modified (environment)`, plus each `!!` |
| `env check` | per M16 | each app row checked on the service its slot names; an Oliva secret reaching a layer service: `!! pdf receives JWT_PASSPHRASE (Oliva's)` unless declared |

**M18 — the risks the decisions of 2026-12-03 introduced (2026-12-03).** Added after OD1/OD5/OD3 to
`tests/compose-semantics-probe.sh` (static: `config` and `buildx bake --print`), run on the maintainer's
2.26.0 and on the runner (throwaway branch, `workflow_dispatch`) on 2.26.0, 2.40.0, 5.0.0, 5.1.3 (the
runner's) and 5.8.1: **identical on all five**, only the number of warning lines differs (4 up to 2.27, 2 after).

*N1, relative paths from `compose/<slot>/dev.yml`* (two levels down; decoy files with the same names next
to the slot file, so a path resolved against the file's own directory would show):

| How it is resolved | bind source | `env_file` | optional `env_file` | `build.context` | named context `oliva` | the layer's build |
|---|---|---|---|---|---|---|
| `compose.yaml` include list, bare call | project | project | project (found, not dropped) | project | project | project |
| the helper's `-f` list, base first | project | project | project | project | project | project |
| include list, called from `compose/backend/deeper/` | project | project | project | project | project | project |
| `buildx bake --print`: `-f` list, `-f compose.yaml`, its own discovery | — | — | — | project | project | project |
| 💥 a `-f` list with a slot file **first** | — | — | — | `compose/gateway/gateway`, **no error from `config`** | — | — |

The project directory is the directory of the first file: with the base first (the include list, the
helper) every path resolves against the project, on every version. A list that starts with a slot file
resolves against that file's directory, silently in `config` (the build fails later). Rule for the helper,
with a test: the base is always first.

*N2, which names Compose discovers* (each file defines a marker service; the services listed are the files
that loaded; from the root and from a subdirectory, same result):

| Files present | Loaded | Reading |
|---|---|---|
| `compose.yaml` + `compose.override.yml` | both, no warning | the `.yml` override is discovered too |
| `compose.yaml` + `compose.override.yaml` | both, no warning | |
| `compose.yml` + either override | both, no warning | |
| either entry + **both** override extensions | the entry + `compose.override.yml`; **`compose.override.yaml` dropped**, warning only | **Compose loads one override**, and `.yml` takes precedence |
| `compose.yaml` + a stray `compose.yml` | `compose.yaml`; `compose.yml` dropped, warning | `compose.yaml` takes precedence over every other entry name |
| `compose.yml` + a stray `docker-compose.yml` | `compose.yml`; the other dropped, warning | |
| `compose.yml` + a leftover `docker-compose.override.yml` | both, **no warning** | as M17 found next to `compose.yaml` |

**Reading:** the per-slot layout holds on every version and through bake. Names: `compose.yaml` as the
entry is right (no stray entry file of an app can beat it); the app's dev file is better named
**`compose.override.yml`** than `.yaml`: it is the override Compose prefers, so a stray file of the other
extension is the one dropped, never the app's, and it matches Oliva's `.yml` everywhere. Any second
override name, and any other entry name next to `compose.yaml` (the old `docker-compose.yml` after the
migration, included), must be named by the guards: Compose either drops one with a mere warning or loads a
hidden fifth file silently.

**M19 — Docker's DNS for a container on two networks (2026-12-03).** Prompted by OD7: on shared infra every
app's backend-image services (`migrate`, `backend`, `scheduler`, `worker`, `realtime-relay`) of every app and
every staging sit on the shared `data_net`, and Compose registers each service's name as an alias on every
network it joins. `tests/phase-d/dns-multinet-probe.sh`: real Compose projects, busybox `httpd` answering its
identity, one external network standing for `data_net`; project A (the app under test), project B (another
app on the host). 20 requests per row. Run on the maintainer's Docker 28.3.3 (Compose 2.26.0) and on the runner's
Docker 29.4.2 (Compose v5.1.3 and 2.26.0), each with the shared network named to sort before and after the app
network: **identical everywhere**.

| A container of A on app + shared asks for | Shared network sorts **before** the app network | Shared network sorts **after** |
|---|---|---|
| `backend` (A's on app + shared, B's on shared) | 2 addresses, **half the requests to B's backend** | A's only |
| `pdf` (A's on app only, B's on app + shared) | **B's only, every request**: A's own `pdf` is never answered | A's only |
| `onlyb` (only B has it, on shared) | B's | B's |
| a container on the app network only, `backend` / `onlyb` | A's / not found | A's / not found |
| a container on the shared network only (the edge, a data peer), `backend` | both, split | both, split |

- **The embedded DNS answers from the first network, in name order, that has the name**, and gives every match
  on that network. Neither the order the networks are listed in nor Compose's per-network `priority` changes it
  (measured: `priority: 1000` on either network, same result).
- **The bare service name is always registered** on a shared network: an extra alias does not replace it
  (`["b-pdf-1","pdf"]` with an alias declared; the service still answers to its bare name).
- **One app's choice breaks another app that did nothing**: A's `pdf` was on its own network only, and B's `pdf`
  joining the shared network took the name over for A.

*With the real names* (`<project>_app_network`, `data_net`, `proxy_net`; ASCII order): an app named after
`data_net` (`ong`, `finanzas-ong`, `viri-engine`) resolves on `data_net` first; one named before it
(`crypto-pulse`) on its own network first. For the gateway and `proxy_net`, the line is `p`.

*What Oliva has today* (read, not exercised on a host; no VPS): no component of Oliva resolves a name that also
exists on a shared network. The services on `data_net` resolve `postgres`, `rabbitmq` (infra's, on `data_net`
only) and `realtime` (on the app network only); `http://backend` is called by the gateway alone, which is not on
`data_net`; `proxy_net` holds `gateway` and `<app>-*` aliases, none of the gateway's upstreams. **That invariant is
written nowhere and nothing checks it**: friction X35.

**Reading for OD7:** `data_net` and `proxy_net` cannot be offered to the app's services in any form (an alias
derived from the project does not help: the bare name stays); a layer service named like an infra service on
`data_net` (`postgres`, `rabbitmq`) would take that name over for its own app when the app network sorts first.

**M20 — the double `--env-file` staging relies on (2026-12-03).** OD8 puts the staging stack's interpolation on
`--env-file .env --env-file .env.staging`. Added to `tests/compose-semantics-probe.sh`; run on 2.26.0 locally and
on the runner on 2.26.0, 2.40.0, 5.0.0, 5.1.3, 5.8.1: **identical on all five**.

| Call | Interpolated (`BOTH` in both files, `ONLYPROD`, `ONLYSTG`) | What `env_file: .env` gives the container |
|---|---|---|
| no `--env-file` (today's staging) | prod, prod, unset | prod |
| `--env-file .env --env-file .env.staging` | **staging**, prod, staging | prod |
| the same reversed | prod, prod, staging | prod |
| **`--env-file .env.staging` alone** | staging, **unset**, staging: `.env` is no longer read | prod |
| a shell variable + both files | the shell wins | prod |
| `COMPOSE_PROFILES` in `.env.staging` only | applies (the profiled service appears) | |
| `COMPOSE_PROJECT_NAME` in `.env.staging` | `-p` wins; without `-p` it names the project | |
| a missing file | error, naming the file | |

Readings: the later file wins, the shell beats both, `env_file` is untouched (OD8 E stands); one `--env-file`
**replaces** the default `.env` (documented), so the helper must always pass both, in that order, a test asserting it.

*Will `--env-file` stay?* Compose's documentation describes several `--env-file` read in order, later files
overriding earlier ones, supported since 2.24.0 (docs.docker.com, "Set, use, and manage variables in a Compose file
with interpolation" and "Environment variables precedence"); no deprecation notice found for the flag or for its
variable form `COMPOSE_ENV_FILES`. The flag has existed since Compose 1.25 (2019). The exposure is contained by
design: only the helper passes it (QD5), CI runs the probe on both ends of the supported range (OD11), and two
documented fallbacks exist if it changed: `COMPOSE_ENV_FILES` (not measured here) and the shell's precedence over
every env file (measured above), both a change in one function.

**Step 0 status (2026-12-02):** M1–M17 done. Next: OD1–OD11 with the maintainer (runbook D,
"Decisions").

### Decisions for phase D (the maintainer's, from 2026-12-03)

**Releases.** X33 ships alone as **1.13.2**, before phase D: the sync to a version is run by the
previous version's `sync.sh`, so the fix has to be in a version of its own (an app on 1.13.0/1.13.1
syncing straight to a release that also renames the compose files would die after the merge, before
the identity rule). Phase D stays **1.14.0** (QD4: a feature with an upgrade action is a minor); the
scaffolding epic moves to **1.15.0**.

**OD2 + OD1 (2026-12-03): how dev loads the layer, and the files.** Decided:

| File | Owner | What |
|---|---|---|
| `compose.yaml` | Oliva | the entry point: one `include` entry with the path list `[compose.base.yml, compose.dev.yml, backend/compose.dev.yml, compose.app.yml]` (b′) |
| `compose.base.yml` | Oliva | today's `docker-compose.yml` |
| `compose.dev.yml` | Oliva | today's override, without the five backend-image services |
| `backend/compose.dev.yml` | slot | the default backend's dev blocks; the app's own in a custom app (OD5) |
| `compose.app.yml` | app | the layer, loaded last in every stack; empty is valid; `init` writes it commented |
| `compose.override.yml` | app | optional, dev only; Compose discovers it and applies it last (b″). Named `.yml`, not `.yaml`, after M18: Compose loads one override and prefers this name |
| `compose.prod.yml`, `compose.staging.yml`, `compose.shared-infra.yml` | Oliva | the three overlays, renamed for one family (Compose never discovers them: consistency only; owned files, so a clean rename in a sync) |

Reasons: (b′) is the only option that resolved like `-f` on every version measured (2.26 to v5.8.1)
and from a subdirectory (M2, M13); (a) goes silent from `backend/` on Compose ≥2.40; a wrapper turns
~21 printed commands and every app's README into wrong advice (M1, group D). The rename of the base and
the override is required, not cosmetic: next to `compose.yaml` the old override would load twice, above
the layer (M17). Two app files because a profile can keep a service out of production but never a
modification (M5). **No staging file**, after checking the measurements again (below).

**Staging, checked against the measurements (not re-run).** M7 measured *values* only; no case was
built to probe *structure*. Going through every way a layer could make staging reach production:

| Path | What staging does | Status |
|---|---|---|
| the layer service itself (`http://pdf:3000` from the backend) | its own `pdf`, in `<app>-staging` on its own `app_network` | measured (M8): safe by construction |
| `proxy_net` | an unprefixed alias shared with production and every app | measured (M8, 6/4): refused by OD7 |
| `data_net` | same mechanism as `proxy_net`: production's backend could resolve staging's `pdf` | **not measured, inferred**: same rule (OD7); a 💥 in step 2 |
| `${VAR}` in the layer | staging's value if `.env.staging` sets it, **production's, silently, if not** | measured (M7, with `--env-file .env --env-file .env.staging`): **not safe by construction** → guard (OD8) |
| `env_file: .env` on a layer service | always production's; the double `--env-file` changes interpolation only | measured (M7) → forbidden; per-stack values go through `environment: {VAR: "${VAR}"}` |
| literal values | the same in both stacks | measured (M7): announced |
| named volume | per project, unless `name:` is fixed | `name:` measured silent (M4) → forbidden |
| bind mount of the checkout (`./pdf-data:/data`) | **production and staging share the directory** (one checkout on a host) | **not measured, not on the list before**: the mechanism is the path itself → OD3/OD8; a 💥 in step 2 |
| a service staging must not run, or only staging runs | a profile on it, `COMPOSE_PROFILES` in `.env.staging` (works only with the double `--env-file`) | mechanism measured on Oliva's `worker` (M7), **not on a layer service**: a 💥 in step 2 |
| an Oliva service modified in staging only | by value: `.env.staging` already reaches the backend-image services | measured (M7, first row) |

So a staging file is not needed: structure differs through profiles, values through interpolation, and
a staging file would close none of the four gaps. But **staging not pointing at production is not given
by the layout**: it needs guards for the four gaps (an interpolated variable `.env.staging` does not set,
`env_file: .env` on a layer service, bind mounts, `data_net`), routed to OD8, OD3 and OD7.

**OD11 (2026-12-03): the minimum Compose version.** Decided:
1. **Minimum 2.26.0**: the lowest version measured (M13: (b′), the key table and the precedence identical
   from 2.26.0 to v5.8.1) and the only 2.x known in use. 2.24 and 2.25 are not measured, so not promised.
2. **A version guard** in `doctor`, `verify` and the deploys, before `down`: below the minimum `verify` is
   red and a deploy aborts with the old stack serving, naming the version found, the minimum and the fix.
3. **CI on both ends**: a job runs the static semantics probe and the layer's static suite on a downloaded
   2.26.0 and on the runner's own Compose. It covers what is not measured on v5 yet (the guards parsing
   `config`, paths in `backend/compose.dev.yml`), and a new Compose changing behaviour turns CI red before
   a deploy meets it.
4. **No ceiling**: pinning a maximum would hold back security fixes; point 3 is the safety net.

The maintainer's machine stays on 2.26.0 during phase D: it is where the minimum gets the live tests
(the shared-infra simulation, the live suites) that CI does not run. Upgrading it is left for after
1.14.0, when CI covers the minimum by itself.

**OD5 (2026-12-03): every slot's dev setup in a file of its own.** Reading Oliva's override block by
block, **every** block assumes an implementation, not only the backend's: Postgres' port, RabbitMQ's
ports, Mercure's key and log level, Caddy's Caddyfile mounts and CSP knob, Vite, Symfony. So the rule is
generic ("remove a slot and see what happens", the ground for every service being replaceable), not a
backend case:
- **Oliva's shared dev file disappears.** Each slot's dev blocks live in **`compose/<slot>/dev.yml`** (one
  directory per slot, R1): one `slot-paths.txt` line per slot for ever (`backend compose/backend/`) once
  per-stack files arrive, and a kind (1.15.0) ships as a directory. `compose.yaml` includes the base, every
  slot's dev file and the app's layer. This replaces OD1's `backend/compose.dev.yml` and `compose.dev.yml`.
- **A slot's files touch only its own services (R2)**, a tested invariant. Slots meet through a contract or a
  knob, never by editing each other's file: the gateway's dev upstream stays in the gateway's file, the
  frontend contract (1.15.0) fixes the dev port, another port is the knob in `.env`.
- **The service → slot map is data read from the ref (R3)**, not code (`OLIVA_BACKEND_IMAGE_SERVICES` today):
  an old `sync.sh` honours data from the ref, never code (M9, #55). The five backend-image services belong
  to the backend slot while they run its image; a worker replaceable on its own later moves its blocks to
  `compose/worker/` once, with the post-merge migration.
- In a default slot the files are Oliva's (owned: drift reported); in a slot not in its default state (custom
  today, a kind from 1.15.0; the rule never says "custom") they are not Oliva's and the slot rule keeps them.
  They must always exist (`include` errors on a missing file); the tools name the fix.
- Not in 1.14.0: the base and the prod/staging overlays also carry implementation-shaped blocks (QC8
  measured the backend's as harmless). Splitting them per slot is 1.15.0's, as `compose/<slot>/<stack>.yml`:
  the helper builds every list, so that is a helper change, not another rename.

Alternatives weighed and left: one dev file now and a split later (a second move of compose content across
syncs, the risk M9/M17 measured), profiles (M5: they gate services, never modifications), a generated compose
(a tracked rendered file drifts, and each sync would regenerate it with the previous version's generator),
`extends` (no answer for the stack overlays).

**OD3 (2026-12-03): what the layer may change in Oliva's services.** The criterion: the layer adds around a
slot, never replaces what the slot is; replacing a slot is declared (`<slot>=…`).

| Key on an Oliva service | Decided | Why |
|---|---|---|
| `environment`, the app's own variables | allowed, key announced (never the value) | finanzas-ong's case |
| `environment`, Oliva's variables | refused | M3: `APP_ENV: dev` flipped production silently; they go through `.env`, where `env check` sees them. Also settles M1's group C question: the trust Oliva ships is the trust the app runs |
| `volumes`, a new target | allowed, announced | viri-engine's case |
| `volumes`, one of Oliva's targets | refused | would hide what the slot is |
| a writable bind mount of the checkout in `compose.app.yml` | stops a staging deploy, naming it | production and staging share the directory; the fix is a named volume (per project) or a path with `${COMPOSE_PROJECT_NAME}` |
| `depends_on`, `labels` | allowed, announced | low risk (M3) |
| `image`, `build`, `command`, `entrypoint`, `user` | refused | they change the implementation, i.e. replace the slot; `image` on a building service renames a host-wide tag (M4) |
| `profiles` | refused | an undeclared "absent" (M3: `backend` disappeared) |
| `ports`, `env_file` | refused | they append and Oliva cannot remove them; `env_file` is not in `config` (M14) and carries production's values into staging (M7) |
| `!reset`, `!override` | refused | they undo any of Oliva's settings |
| `healthcheck` | refused | a weakened backend healthcheck hides a crash |
| `networks` | refused | M8: it can join `proxy_net` |

On **any** service, Oliva's or the app's, in every stack: `container_name`, `name:` on volumes and networks,
`network_mode` are errors. In the **dev-only** file (`compose.override.yaml`) the rule relaxes: `ports`,
`command` and the rest are allowed and announced (nothing there reaches production); isolation and `image:`
on a building service stay refused. Every refusal acts before `down` and says how to do the same the
allowed way.

**Implemented as an allowlist (R4):** on Oliva's services only the allowed keys pass and anything else is
refused, so a key Compose adds in a future version is refused, not let through silently. The protected
variables are computed: what Oliva's own `config` (without the layer) sets, plus `scripts/oliva/env.manifest`,
so they follow Oliva as it adds variables.

**OD3, the variables, amended (2026-12-03, step 3, after a measurement).** "What Oliva's own `config` sets"
cannot be computed: `config` folds `env_file` into `environment` with and without `--no-normalize`, and
`--no-interpolate` fails to validate Oliva's files on 2.26 (`stop_grace_period: ${…}`), so the baseline holds the
whole `.env`, the app's own variables too (finanzas-ong's `MAILER_DSN` would have been refused). And Oliva's
`env.manifest` (13 rows) leaves out `MERCURE_URL`, `APP_ENV`, `CADDY_*`, and what Symfony reads with no file setting
it (`APP_DEBUG`). Decided (the maintainer): **an allowlist through the app's manifest.** The layer may add to an
Oliva service only a variable declared in the app's `env.manifest` (positively the app's), announced by key; any
other is refused, naming the fix (declare it). A row of the app's manifest that names one of Oliva's variables (its
manifest, the `environment` keys of its compose files, and an owned list of the rest) is a manifest error, so the
allowlist cannot be widened by declaring `APP_ENV`. Same reasoning as R4: what Oliva does not know is refused.

**OD4 (2026-12-03): images the app's services use.**
- **A. Names.** A layer service that builds **must** declare `image: ${COMPOSE_PROJECT_NAME}-<svc>:${OLIVA_STACK:-dev}`
  (written by `init`'s template). The helper exports `OLIVA_STACK` (`dev`, `prod`, `staging`); a bare call can only
  be dev (it goes through `compose.yaml`), so the default is right by construction. Without `image:`, dev and prod
  builds of one project share `<project>-<svc>:latest` (`verify` and CI build both under one name): a dev-only
  build change makes one run the other's image (M6); any other `image:` renames a host-wide tag (M4). The guard
  reads the layer's **text** for the exact form and the resolved `config` for the `<project>-` prefix. New risk: an
  `OLIVA_STACK` exported in a shell (X30's class): `doctor` names it next to the `COMPOSE_*` (M13); the commands
  printed for people come from the helper and carry `OLIVA_STACK=prod`.
- **B. Healthcheck.** In `compose.app.yml`, a service with restart `always`, `unless-stopped` or `on-failure` must
  have a healthcheck (compose or the image's `HEALTHCHECK`, not disabled), or it is refused before `down` (M11: a
  crash loop passes `--wait` as `Healthy`). No restart policy: `--wait` already turns red on a crash at start (M11);
  announced (a later crash leaves it down). A one-shot exiting 0 (as `migrate`) is exempt. The image's healthcheck is
  only visible with the image on the host (M14), so the check runs after the build and the pull (X34), before
  `down`. In the dev-only file: announced, not refused (OD3). **X31 is fixed in 1.14.0**: Oliva's `frontend`, the only
  long-running service of Oliva's with no healthcheck (none in compose nor in its image, dev or prod; backend,
  gateway and realtime carry one in their image), gets one, and a test makes it an invariant.
- **C. Security.** `deps.sh audit` also scans the layer's images (pulled ones by reference, built ones by name when
  present); an image with no tag or `:latest` is announced (a moving version tag such as `gotenberg/gotenberg:8` is not).
- **D.** The image gate does not apply to the app's services: the contract is the backend's.
- **X34 in 1.14.0**: `docker compose pull --policy missing --ignore-buildable` before `down` in the deploys (both
  flags exist on 2.26.0; exactly what `up` would pull afterwards); a failed pull aborts with the old stack serving.

**OD7 (2026-12-03): networks of the app's services**, after M8 and M19.
1. **`app_network` required** on every layer service (written by `init`'s template); without it, an error before
   `down` (M8: unreachable, and `up --wait` green).
2. **`data_net` and `proxy_net` refused in every form** for the app's services. A project-derived alias does not
   help: the bare name stays registered (M19), and one app's service there takes the name over for others. The edge
   reaches an app service only through the gateway (`gateway/app.d/*.caddy`).
3. **Networks of the project's own** (an internal network between a service and its sidecar) allowed, never with
   `name:` or `external`.
4. **Reserved names**: a layer service may not be named like an infra service on `data_net` (`postgres`,
   `rabbitmq`): with the app network sorting first it would take that name over in its own app's `DATABASE_URL`
   (M19). The list is data.
5. **A stated limit**: on shared infra a layer service cannot reach the shared Postgres (standalone it can:
   `database` is on `app_network`, M8). Announced in the docs and in the layer report; lifted by X35's fix.

**X35 (decided 2026-12-03, option a):** 1.14.0 carries a **check** where the agent acts (`doctor`, `verify`, the
deploys): from each service on a shared network, Oliva's service names must resolve to this project's containers
only. It detects a collision when it appears and stays after the real fix. The real fix, **a shared network per
project** (infra connects `postgres`/`rabbitmq` to `<project>_data` and the edge to `<project>_edge`), is an item of
its own. Shared infra is Oliva's to decide (the maintainer, 2026-12-03: it will be a kit Oliva offers,
`oliva-shared-infra`), so that design belongs to Oliva, together with the kit.

**OD8 (2026-12-03): staging.**
- **A.** The helper builds the staging stack with `--env-file .env --env-file .env.staging` (always both, in that
  order: M20): a `${VAR}` takes staging's value when `.env.staging` sets it. Oliva's own staging `config` is
  byte-identical with it (M7).
- **B.** `COMPOSE_PROFILES` in `.env.staging` applies to staging only; absent, `.env`'s is inherited as today. An app
  that already had the line sees its meaning change: announced by the staging deploy and the upgrade note.
- **C.** Nothing is inherited from production unseen (X26's rule, extended): an app variable the layer interpolates,
  or one in the app's `env.manifest`, that `.env.staging` does not set stops the staging deploy, naming it. The fix is
  to set it there, even to production's value, so sharing is a decision. Today staging's backend inherits the whole
  `.env` silently: production's mail, payment and third-party keys.
- **D. X36 fixed in 1.14.0:** `./oliva env init` gives staging secrets of its own in `.env.staging` (`APP_SECRET`,
  `JWT_PASSPHRASE`, the Mercure keys) and its own key pair in `secrets/jwt-staging`, mounted by the staging overlay over
  `/app/config/jwt` (same target replaces: M3); `env check` errors on a staging secret equal to production's; hosts
  already running staging get a `[host, guard: env]` action (staging users log in again).
- **E.** `env_file` refused on every service of `compose.app.yml` (production's values into staging, M7; every one of
  Oliva's secrets into the service, M16); values go through `environment: {VAR: "${VAR}"}`. Allowed and announced in
  the dev-only file.
- **F.** Already decided: a writable bind mount stops a staging deploy (OD3), `data_net` refused (OD7), the pull
  before `down` (X34) in `deploy-staging.sh` too.

**OD6 (2026-12-03): migrating each app's override.** M9's prototype wrote the extracted edits into the layer; that
was wrong for the design decided since: today's override is **dev only**, the layer is every stack, so finanzas-ong's
`MAILER_DSN: smtp://mailpit` would have reached production. Decided:
1. **Where things go:** the override's edits go to **`compose.override.yml`** (dev only, OD3's dev rules); in a custom
   app, the backend-image services' blocks go to `compose/backend/dev.yml` (its own); `compose.app.yml` is born empty,
   from the template.
2. **When:** after the merge, in the new code, never in the merge step (the previous version's `sync.sh` runs the
   merge, M9): in **`./oliva init --adopt`**, named by a `[merge, guard: compose-layout]` action (1.7.0's
   `[merge, guard: app]` → `init --adopt` is the precedent).
3. **From history, not the tree:** the app's override from the merge's first parent, Oliva's from the merge base;
   the result is the same whatever git did (conflict, silent carry, clean: M9).
4. **How:** a service the app **added** is copied **as text** (comments and `${VAR}` kept); a **modification** of an
   Oliva service comes from the resolved `config` diff (M9), and one that carries a variable stops, named.
5. **Proven before writing:** the dev `config` of the new layout equals the app's before the sync (M15); otherwise
   **nothing is written** and the difference is named.
6. **Stops, naming each:** a removal of something of Oliva's (a layer cannot remove), a variable in a modification, a
   key refused even in dev (isolation, `image:` on a building service), a YAML anchor that does not resolve, a
   `COMPOSE_FILE` in the machine's `.env`.
7. **The `compose-layout` guard:** red in `verify`, `doctor` and the deploys (before `down`) while a file of the old
   layout remains, or one of Oliva's compose files differs from its version's (the silent carry `config` does not
   show: viri-engine in M9).
8. **The proof:** copies of the three apps synced **by the real path** with their own old `sync.sh` (1.5.1, 1.10.0),
   then `init --adopt`, then `verify`.

**`init --adopt` gains a second job, and it must be stated everywhere it is described.** Until 1.13.x it marks an
existing app (`.oliva-app`) and creates any identity file it lacks (1.7.0). From 1.14.0 it also **brings the checkout
to the current compose layout**. Same contract as before: idempotent (an app already on the layout: "nothing to
adopt", rc 0), never overwrites or deletes a file of the app's without saying so, prints each thing it did and each
thing it refused, writes nothing when its proof fails. Where it is stated (step 7, each one tested or grepped): the
usage header of `scripts/oliva/init.sh` and `./oliva help`; `docs/oliva/agent-guide.md` (the sync flow:
"after a sync that changes the layout, `./oliva init --adopt`"); `docs/oliva/actualizaciones.md`; the `## 1.14.0`
action in `UPGRADING.md`; the message of the `compose-layout` guard, which names the command; and `sync.sh start`'s
closing lines when the merge brought the new layout (from 1.14.0's script on; the 1.14.0 crossing itself relies on
the action and the guard, since the previous script runs it).

**OD9 (2026-12-03): CI.**
1. **File lists from the helper:** a step runs `./oliva compose-files <stack>` (prints the list; not a wrapper, the
   same command feeds the commands printed for people). bake-action gets it in `files:` with **no fixed `targets:`**,
   so it builds every service with `build:`, the layer's included (M11: with today's fixed targets the layer is not
   built and `up --no-build` fails confusingly). `prod-config` and `env-contract` use the same helper.
2. **The smoke stack starts the layer** (the bare `up --wait` loads it through `compose.yaml`); with OD4-B a layer
   service in a crash loop turns CI red. The log prints the layer report's line (OD10).
3. **The layer's rules run in CI:** `verify`'s static step `layer` (OD3, OD4, OD7, OD8) on every push.
4. **`conformance` unchanged:** hermetic, never loads the layer (M1, group C).
5. **A positive control, job `app-layer`** (the `custom-backend` pattern): births an app, adds a layer service the
   backend calls, with a healthcheck; builds and starts it through the helper, checks it is reached from the backend,
   then the static 💥. In an app it finds no `tests/` and says so.
6. **Both ends of Compose (OD11):** a job runs the semantics probe and the layer's static suite on a downloaded
   2.26.0 and on the runner's version; Oliva's only (skipped with a notice in an app).
7. **`lint`:** hadolint also on the Dockerfiles of the services the layer builds, **not blocking** (the app's file;
   as `backend/Dockerfile` in a custom app today).
8. **`image-scan`:** stays report-only; with OD4-C `deps.sh scan-images`' list includes the layer's images.
9. **Domain tests of the app's services are the app's**, in a workflow of its own (`.github/workflows/<app>.yml`);
   the guide shows an example.

New risk, not measured before deciding: bake-action on the runner's buildx (0.39.1) with the helper's list (M11
measured one include level, M18 two, both with the local buildx 0.26.1 or `--print`). The proof is the branch's CI
run in the method (point 7): no release without a green `workflow_dispatch` of the branch.

**OD10 (2026-12-03): what the tools say.** One line per fact, keys never values, each `!!` says the allowed way.
An app with no layer sees nothing new about the layer; the X35 and X36 checks are new for every app.
1. **Before `down`** (`deploy.sh`, `deploy-staging.sh`, after build and pull): the layer block of M14; every `!!`
   of OD3, OD4, OD7, OD8 aborts with the old stack serving. The `env_file` and exact-`image:` rules read the layer's
   text (`config` inlines `env_file`, M14); the rest the resolved `config`; the healthcheck rule after the pull.
2. **After `up --wait`:** `layer: pdf healthy, mailpit healthy` (`running, not checked` with no restart policy and
   no healthcheck).
3. **`verify` step `layer`**, dev and prod: PASS with the summary, FAIL on any `!!`, SKIP on an empty layer; in the
   dev-only file the relaxed rules are announced, isolation still fails.
4. **`doctor`:** one line (`layer  2 added (mailpit, pdf), backend modified (environment)`), each `!!`, the old
   layout's leftovers (`compose-layout`, OD6).
5. **`env check`:**
   - each row of the app's manifest is checked on **the service its SLOT column names** when that is a layer
     service (M16's false negative and false positive);
   - **an Oliva secret reaching a layer service is an error** unless declared with a new KIND, **`share`**, in the
     app's manifest (`MERCURE_JWT_SECRET  ws-bridge  share  -`), announced on every run; a `share` row on a variable
     that is not an Oliva secret, or on a service that is not the layer's, is a manifest error;
   - **compared by value too**, in memory: any value a layer service receives equal to an Oliva secret's is a leak,
     whatever its name (`PDF_KEY: "${JWT_PASSPHRASE}"`); the message names the service's variable and the secret;
   - **a bind of `./secrets` or anything under it** into a layer service is the same leak, unless declared
     (`secrets/jwt  ws-bridge  share  -`); `public.pem` alone, read-only, is announced, not refused;
   - staging: each app variable `.env.staging` does not set (OD8 C), each secret equal to production's (OD8 D);
   - **no value, hash or fragment of a secret is ever printed**: the comparison is trusted in memory.
6. **X35, static and before `down`** (refines OD7's check): from `docker network inspect`/`docker inspect`, red when a
   name this project resolves from a service on a shared network is registered there by **another** project. The names
   resolved: the hosts of `DATABASE_URL`, `RABBITMQ_DSN`, `MERCURE_URL`, the gateway's upstreams, the layer's service
   names (not every Oliva name: every app's `backend` is on `data_net`, so that would always be red). Independent of the
   name order (M19's order is undocumented). In `doctor`, `verify`, the deploys. **Once implemented, verified against
   every case** (the maintainer's request): both name orders, a non-Compose container, infra's own services, a
   pre-1.9.0 frontend, prod and its staging.
7. **One implementation** (`scripts/lib/layer-guard.sh`, self-contained like `scripts/lib`, gotcha 33), used by the
   four tools: the same fact in the same words everywhere.

New risk, covered by the phase's suite on the runner: X35's check reads `DNSNames`/`Aliases` from `docker inspect`
(M19 read them on Docker 28.3.3 and 29.4.2; `DNSNames` exists since API 1.44, Docker 25).

## Phase C step 0 (2026-11-27, on 1.12.1)

Read-only inventory of everything that assumes PHP, Symfony or composer, run against `main`
at `7538c2b`, plus one spike (C3). Its purpose is to settle the open questions below with
evidence. Each question names what the inventory found for it and what is still unmeasured.

### Two shapes of "replaced", found in the code

- **In the slot.** The app ships its own `backend/Dockerfile` (targets `dev`, `prod`,
  `staging`; `oliva-migrate`, and `oliva-seed` outside `prod`) and the `backend` service stays.
  The compose files need no change: every backend-image service builds `context: ./backend`
  through `x-backend-build`. `migrate`, the healthcheck, `oliva-seed` in staging and
  `./oliva conformance` all keep working, because they speak the contract and not PHP. The
  contract already names this shape ("Image: `backend/Dockerfile`").
- **Out of the stack.** `GATEWAY_BACKEND_UPSTREAM` points somewhere else (the phase-3 probe of
  `E-unbundle-roles`). `env check` already *infers* this one: `REPLACED[backend]` is set only
  from the gateway's upstream. Nothing of Oliva reaches its migrations or its seed.

An in-slot replacement is invisible to `env check` today: `REPLACED[backend]` stays empty.

### Inventory

| # | Where | What it assumes | With a non-PHP backend in the slot |
|---|---|---|---|
| I1 | `backend_health_guard` (`scripts/lib/backend-guard.sh`), run by `verify` and both deploys before `down` | a Symfony route to `/health` in `backend/src` or `config/routes` | **loud false positive:** aborts every deploy and turns `verify` red |
| I2 | `build_guard` (same file) | nothing: reads the resolved `build:` and the Dockerfile's stages | works as is |
| I3 | `dev_cache_stale_check` (same file; `doctor`, `verify` `dev-cache`) | `backend/var/cache/dev` | returns 0, because the directory is absent. Harmless, but it reports PASS for a check that never ran |
| I4 | `queue_guard` (`scripts/lib/queue-guard.sh`) | `messenger.yaml` and `#[AsMessage]` in `backend/src` | **silent pass:** a replacement that enqueues to RabbitMQ with no worker gets 0 |
| I5 | `realtime_guard` (same file) | `Symfony\Component\Mercure` in `backend/src` | **silent pass:** one that publishes to the hub without the `realtime` profile gets 0 |
| I6 | `env check`: manifest rows `APP_SECRET`, `JWT_PASSPHRASE`, `SYMFONY_TRUSTED_HOSTS` (slot `backend`); JWT key pair checks; trusted-hosts checks | these are gated on `-z REPLACED[backend]`, which only the gateway's upstream sets | the Symfony checks run: "no JWT key pair" is an **error**, so the deploys abort on a backend that may not use JWT at all |
| I7 | `oliva_in_keydir` (`env-check.sh`), the JWT `chown` in `env.sh` | the `frankenphp_upstream` image parsed from `backend/Dockerfile` | empty image name, so `docker run` fails. Only reached when the key is root-owned |
| I8 | `verify`: `php-version`, `worker-mode`, `dev-cache`, `migrations`, `schema`, `phpunit`, `prod-worker`, `ci-build` | PHP, FrankenPHP, `bin/console`, `php-extensions.txt` | red, or a meaningless PASS (`dev-cache`) |
| I9 | `verify`: `health` (`be curl`), `mercure` (publishes with `be sh -c curl`) | `curl` and `sh` inside the backend image | red on a minimal image. `gateway` already checks `/health` from the host, slot-neutral |
| I10 | `doctor`: `migraciones` (`bin/console`), `imagen vs fuente` (composer hashes baked in the image), `symfony cache`, `usuario del backend` (`id` in the image), `archivos de root` (`backend/config`, `src`…) | PHP layout and tooling | mixed: some say "omitted", one runs `bin/console` and prints its failure |
| I11 | `docker-compose.yml` (owned): `worker` `oliva-consume`, `realtime-relay` `oliva-relay`, `scheduler` from the backend image | the backend-tied family (Q2) inside the backend image | a profile turned on with an image that lacks the executable fails at `up`, **after `down`**. Since X21 the deploys build before `down`, so a guard could now inspect the *built* image before stopping anything |
| I12 | `docker-compose.override.yml` (SHARED): bind mounts of `backend/src`, `config`, `migrations`, `var`, `public`, `tests`, `backend/.env`, `phpunit.dist.xml`, the FrankenPHP Caddyfiles and ini | the Symfony layout under `/app` | **unmeasured:** it may shadow the replacement's own `/app/...` paths; a missing `backend/.env` makes Docker create a directory there |
| I13 | `docker-compose.prod.yml`, `staging.yml` (owned): `APP_ENV`, `./secrets/jwt:/app/config/jwt:ro`, scheduler `supercronic` | Symfony's JWT path, baked into an Oliva-owned file | probably harmless (an env var, a read-only mount) but PHP-shaped; **unmeasured** |
| I14 | `sync.sh` | a flat `owned-paths.txt`; `locks` and `require_bounded_constraints` assume `backend/composer.json` | the merge keeps bringing `backend/Dockerfile` and `backend/frankenphp/`; once the app deletes them, every Oliva change there is a modify/delete conflict. `locks` fails with no composer file. **The identity rule** (restore the app's version after the merge, existence included) **is the pattern that fits** |
| I15 | `deps.sh` | `report_composer`, `check_php_runtime`, `check_frankenphp_runtime`, `update` (composer); images, yarn, actions and Trivy are slot-neutral since X22 | composer and runtime parts fail or report nonsense |
| I16 | `release.sh` composer audit | Oliva's own repository only, never an app | **out of scope** |
| I17 | `ci.yml` (owned): `tests` (`bin/console`, PHPUnit), `prod-config` (`FRANKENPHP_CONFIG`, `oliva-consume`), `composer-constraints`, hadolint on `backend/Dockerfile` | PHP | red. `conformance` (bake `prod`/`staging`, then the suite) is slot-neutral. `OLIVA_CI_SKIP` (a repo variable) already exists as a per-repo opt-out |
| I18 | `init.sh` | no service flags | the demo removal (delete files, render templates) is the precedent for leaving the default's code out at birth |
| I19 | `conformance.sh` | image and HTTP only | slot-neutral ✓ (the K6 `docker run --entrypoint oliva-seed` included) |
| I20 | `lib.sh` `backend_base_image`, `composer_tool_image` | `FROM … AS frankenphp_upstream` | used by deps and locks only |

Count: three loud false positives (I1, I6, I8/I9/I17 by step), two silent passes (I4, I5),
one meaningless PASS (I3), two unmeasured hazards (I12, I13), one sync trap (I14).

### Spike C3: the trusted-proxy clause, exercised from outside the app's code

A PHP file **outside `backend/src`**, piped into the dev backend (`php /dev/stdin`), boots
`App\Kernel` (the app's real configuration) and asks `Request::getClientIp()` for a forged
`X-Forwarded-For: 6.6.6.6`:

| Run | Private peer `172.19.0.5` | Public peer `8.8.8.8` |
|---|---|---|
| Kernel booted, shipped config (`PRIVATE_SUBNETS`) | `6.6.6.6` (trusted, correct) | `8.8.8.8` (forgery dropped, correct) |
| Control: kernel **not** booted | `172.19.0.5` | `8.8.8.8` |
| Negative control: `SYMFONY_TRUSTED_PROXIES=0.0.0.0/0` | `6.6.6.6` | **`6.6.6.6`** (forgery accepted: detected) |
| Negative control: `127.0.0.1/32` | **`172.19.0.5`** (gateway not trusted: detected) | `8.8.8.8` |

So it can be done. The kernel boot is what applies the framework's configuration, and both
misconfigurations show. This tests the framework and the configuration, not only the
environment variable, and it needs **no HTTP route at all**, because it runs as an exec in the
throwaway harness, so it adds no attack surface. Its limit: code in `public/index.php` (or a
listener that changes trust per request) is not exercised. The SIGTERM-with-a-request-in-flight
clause does need an HTTP request that takes a known time, so the exec form does not cover it.

### Open questions for phase C

Each one is to be decided with the maintainer, point by point. "Found" is the evidence above;
"Still to measure" is what a step of the runbook has to settle before or while building.

| # | Question | Found | Still to measure |
|---|---|---|---|
| QC1 | Which shape does `backend=external` mean: in the slot, out of the stack, or both (two values)? | In-slot needs no compose change and keeps migrate, seed and conformance; out-of-stack is already inferred and leaves migrations outside Oliva. **Also found:** with the gateway's upstream pointed elsewhere, the local `backend` and `migrate` still build and run (no profile), so Oliva's migrations still apply to `DATABASE_URL` | **decided**, see "Decisions for phase C" |
| QC2 | Where the declared state and the contract card live, and where the conformance verdict is kept | `.oliva-app` is tracked and read by `doctor`, `verify` and `sync`. For `doctor` to say "declared, not tested **for this image**", the verdict has to be machine state tied to an image id: a gitignored `.oliva/` file, like `audit-state` | **decided**, see "Decisions for phase C" |
| QC3 | What `init --backend=external` removes, what it scaffolds, and with which flags it refuses | Removing default code at birth has a precedent (the demo). `--demo` publishes from PHP (incompatible). Q1 says birth only, which leaves `--adopt` and switching an existing app open | **decided**, see "Decisions for phase C" |
| QC4 | Ownership in `sync.sh`: the format of slot tags in `owned-paths.txt`, and what a sync does with those paths | The identity rule is the fitting mechanism (I14). `locks` must skip composer. SHARED files with PHP content (`backend/config/**`, `composer.json`, the dev override) are not owned, so they need their own rule | **decided and prototyped**, see "Decisions for phase C" |
| QC5 | What replaces each blind or falsely loud guard (I1, I4, I5, I6) | `OLIVA_QUEUE_CONSUMER=external` is the existing declaration pattern. A new **image-level guard after the build and before `down`** becomes possible thanks to X21: the executables the enabled profiles need (`oliva-migrate`, `oliva-seed` in staging, `oliva-consume`, `oliva-relay`, `supercronic`) | **decided**, see "Decisions for phase C"; point (1) under watch |
| QC6 | How `verify`, `doctor` and CI become slot-aware | SKIP lines that name "outside Oliva's net" (§4). CI can read `.oliva-app` in a step instead of each app setting `OLIVA_CI_SKIP`. `health`/`mercure` in verify assume `curl`/`sh` in the image (I9) | **decided**, see "Decisions for phase C" |
| QC7 | The C3 probe: an exec or an HTTP route, and how a replacement offers it | The exec form works for the trusted-proxy clause with zero surface (spike). SIGTERM in flight needs HTTP | **decided**, see "Decisions for phase C" |
| QC8 | The backend-tied family under a replacement (Q2 in detail): Oliva-owned overlays with PHP-shaped values (I13) and the dev override (I12) | prod and staging set `APP_ENV`, mount `/app/config/jwt`, run `supercronic` | **decided**, see "Decisions for phase C" |
| QC9 | The proof, and the release | Phase B's positive control (a Python backend) was scratch and is gone. Q5 asks to re-run the phase-3 probe at the end | **decided**, see "Decisions for phase C" |
| QC10 | The realtime relay under a custom backend (found in step 6, C6-F4) | The `realtime` profile starts the hub and `realtime-relay`, which runs `oliva-relay` from the backend image and waits for a healthy backend. A custom backend that publishes straight to `MERCURE_URL` (no queue) has no `oliva-relay`: with `realtime` on, the relay never starts (measured: `up --wait` fails); the gate catches it before `down` | **decided (b)**, see "Decisions for phase C" |

### Decisions for phase C (the maintainer's)

| # | Question | Decision |
|---|---|---|
| QC1 (2026-11-27) | The shape of a replaced backend | **In the slot, and the state is called `backend=custom`.** The app ships its own `backend/Dockerfile` and its code in `backend/`; the `backend` service stays and every contract hook keeps working. The reason goes beyond "no compose change": the universal template is a contract, not a set of variables, so whoever brings their own backend pays the price of putting it in that place and honouring those rules. **That price must be fully understood by anyone who does it**, said in an informative, not discouraging, but very clear way (the contract document, the birth output, the card). `external`/`remote` is kept for the out-of-stack case, which needs the `absent` state (Q2) and is later work. **Plus, in this phase:** close the silent failure of today's hybrid. When `env check` infers `REPLACED[backend]` from the gateway's upstream while the default `backend` is still in the stack, it warns that the default backend still runs and its migrations still apply to `DATABASE_URL` |
| QC2 (2026-11-27) | Where the state, the contract card and the conformance verdict live | **Three places, by nature.** (1) The **state**: `backend=custom` in `.oliva-app` (tracked, `key=value`, already read by `doctor`, `verify`, `sync`). (2) The **card**: `backend/CONTRACT.md`, tracked, written by `init` from a template (mandatory clauses first), the app's identity afterwards (Oliva never writes it again). Prose for the person, **and read by a machine**: each clause carries `Status: pending \| done`, which the tools count. Reading it is part of Oliva's philosophy of making things easy for vibecoders. (3) The **verdict** of `./oliva conformance`: gitignored machine state in `.oliva/conformance-state` (the image tested, when, the result per K), like `audit-state`, so a new build is never mistaken for a tested one. **Nothing about them may be silent.** The card is not a configuration format, but its details matter as much as one, and the tools must show that: a missing or unreadable card, a clause still `pending`, an image never tested or changed since the last run, a failed K — each one prints on every run of `doctor`, `verify` and the deploys, with its fix. How loud each one is (warning, red, deploy stops) is settled in QC5/QC6, with Q3 as the floor: a failing mandatory clause stops a deploy |
| QC3 (2026-11-27) | What `init --backend=custom` removes, scaffolds and refuses | **Removes `backend/` whole** (nothing of the default serves another stack; "`backend/` is yours" is simpler than a list of exceptions) and `docs/examples/*.php.example`. **Scaffolds** `backend/CONTRACT.md` (every clause `pending`, mandatory first), `backend/Dockerfile` and `backend=custom` in `.oliva-app`; rewrites `.env.backend` without the FrankenPHP/Caddy variables (keeps `MERCURE_URL`, `MERCURE_PUBLIC_URL`). **The Dockerfile asks for ONE stage, not three**: the app fills `FROM <anything> AS app` (a language image, or an image it already has), and Oliva's targets are one-line aliases, `FROM app AS prod`, `FROM app AS staging` (where a seed is added, so it never reaches prod), `FROM staging AS dev`. Each alias is replaced only if the app wants (1 ≤ N ≤ 3 stages of its own). The compose files and `build_guard` do not change. Unfilled, the build fails in one place with a message that points to the card. **No working example** that would pass conformance while being no backend (a lying green). Measured (busybox control filling only `app`): `prod` has `oliva-migrate` and no `oliva-seed`; `staging` and `dev` have both; the unfilled scaffold fails with its message. **Refuses** `--demo` with `--backend=custom` (the demo publishes from PHP), saying why. **`--adopt --backend=custom` is a declaration only**: it writes the marker and a card if missing, deletes nothing, for an app whose `backend/` already holds a non-PHP backend. It refuses, out loud, when `backend/` is still Oliva's default (`backend/Dockerfile` with `frankenphp_upstream`): converting an existing PHP app is not a birth choice, the schema and data are implementation (Q1), and the path is a new app born custom. `--backend=default` is an explicit no-op. **The birth output states the price** (QC1): what becomes the app's (deps, CVEs, tests, schema, seed safety inside the backend), what Oliva still guarantees (routing, gateway, infra, deploy, the contract tested from outside), which checks will say `SKIP (backend custom)`, and the next steps (fill the `app` stage and the card, run `./oliva conformance`). Carried to QC5: whether an `oliva-seed` that prints "no seed" and exits 0 honours the Seed clause (the structural point is its absence from prod) |
| QC4 (2026-11-27) | Ownership in `sync.sh` for a replaced slot | **A list of its own, `scripts/oliva/slot-paths.txt`** (Oliva's): `<slot> <path>` lines, `backend backend/` and `backend docs/examples/`. Not tags in `owned-paths.txt`, because the rule is the inverse: under `backend=custom` those paths become **the app's**, including the ones that are not owned today (`src/`, `config/`, `composer.json`); another replaceable slot later is one more line. **After every merge, clean or not**, `sync.sh start` puts those paths back exactly as they were before the merge, existence included (the identity rule's idea), and prints a visible block listing what Oliva changed there and did not apply. **A file Oliva moves out of a replaced slot** (rename/delete conflict at a destination outside it) is taken from Oliva, since the app never had it. Drift ignores those paths; `sync.sh locks` says `SKIP composer (backend=custom)` and does yarn; the "Oliva changed dependencies" line leaves out replaced-slot files. **Upgrade actions** that only concern the default backend carry a new label part, `slot: backend=default`: not pending in a custom app (`doctor`, deploys), still shown in the notes as "(default backend only)", validated by `release.sh`. Anything Oliva ever needs from a custom backend travels through the contract and `UPGRADING.md`, with a guard, never by writing into `backend/`. `docker-compose.override.yml` and `.env.backend` are QC8. **Proven** with a prototype in the app's real `sync.sh` and real `sync.sh start` runs on throwaway apps born from `release` (see "QC4 measurements") |
| QC5 (2026-11-27) | What replaces the blind and falsely loud guards | **(1) A pre-`down` image gate, for both backends**, replacing the Symfony route grep (I1): on the image about to be deployed, after the build, the resolved `command` of every enabled backend-image service exists and is executable, `oliva-seed` absent from prod and present in staging (no execution, no shell needed), `/health` answers 200 JSON with no database, SIGTERM stops it within 10 s. Runs in `deploy.sh`, `deploy-staging.sh` and `verify` (after `prod-build`), with the environment as Compose resolves it and the app's gateway image as probe. Q3's mandatory clauses (Server, Migrate, Seed, Signals) now really stop a deploy, the default's too; the full suite stays in CI and `./oliva conformance`. Measured G1–G15. **Under watch (the maintainer's request), not settled by the measurements:** its cost per deploy (2–3 s measured on a dev machine), its start bound (30 s) against a slow-booting backend, and any false negative (the prototype already produced one, on the environment). Each implementation gate, the end-to-end proof (QC9) and the first real deploys record its time and result; a false negative or a bound too tight goes to the friction log at once; reviewed with the maintainer before 1.13.0 ships. **(2) Queues, realtime, cron under a custom backend** (I4, I5): three card declarations, `Uses queues`, `Publishes realtime`, `Runs scheduled tasks` (`yes`/`no`): `yes` with the profile off is an error (deploys abort, as today), `no` with it on is an inconsistency warning (the gate still demands the executable), undeclared or `pending` warns on every run. **(3) `env check`** (I6): under custom, Oliva's `backend`-slot manifest rows are skipped and announced in one line; the app's own `env.manifest` rows are still checked; `env init` makes no JWT pair; plus the hybrid warning of QC1. **(4) Card severities** (carried from QC2): missing or unreadable card → error (`verify` red, deploys abort: the guards of (2) would be blind); a mandatory clause `pending` → warning on every run (the gate measures the real thing; when it passes, the warning asks to update the card); conformance verdict missing or stale for the current image → warning in `doctor` and `verify`, a failed mandatory K → `verify` red; deploys use the gate, not the verdict (it lives on the development machine). **(5) Seed with nothing to seed:** an `oliva-seed` that says so and exits 0 honours the clause (its absence from prod is the structural point); added to the contract |
| QC6 (2026-11-27) | How `verify`, `doctor` and CI become slot-aware | **One format:** a check that does not apply prints `SKIP <step> (backend=custom: outside Oliva's net)`, and the run closes with one line naming every check that is the custom backend's own. **`verify`:** `env`, `app`, `queue`, `up`, `gateway`, `prod-build` unchanged (with QC5); `app` also checks the card; `backend` becomes the QC5 gate, after `prod-build`; `health` and `mercure` run **from the gateway container** for both backends (measured: `/health` 200 JSON and 404 control; a private update reaches the token subscriber and not the anonymous one, a wrong key gets 401; the publisher key read from `realtime`, the URL the backend's resolved `MERCURE_URL`), so no tool is needed in the backend image; `migrations`: Doctrine's check for the default, the last `migrate` exit 0 for custom; `php-version`, `worker-mode`, `dev-cache`, `schema`, `prod-worker`, `ci-build` SKIP under custom; a new `conformance` step reads the verdict for the current image, custom only (the default asks for nothing; Oliva's CI tests it). **`doctor`:** shows `backend=custom`, the card's pending clauses and declarations and the verdict; Doctrine status, image-vs-source hashes, Symfony cache and root files SKIP; the backend's UID read from `/proc/<pid>` on the host, no exec (measured: 1000; "not measurable" off Linux). **CI (`ci.yml`):** a first step reads `.oliva-app`; PHP steps (Doctrine, schema, `composer-constraints`, the `FRANKENPHP_CONFIG` check) run only for the default, and a `::notice` lists what a custom run skipped; `conformance` runs for both and is the custom backend's proof in CI; hadolint on a custom `backend/Dockerfile` runs **without blocking** (the app's code, not Oliva's gate); Trivy, env-contract, the neutral part of prod-config, shell-pipes, deps-script unchanged; `OLIVA_CI_SKIP` stays. **New recommended clause, designed in this phase: `oliva-test`**, an executable in the dev (and staging) image that runs the backend's tests and exits non-zero on a failure. `verify` (step `phpunit` becomes `tests`) and CI run it when present; absent, they print "no tests declared (recommended clause oliva-test)" on every run. **The default fills it out of the box** (`scripts/lib/test-db.sh` + PHPUnit behind `oliva-test`), so one step serves both backends |
| QC7 (2026-11-27) | The probe for the two declared clauses | **The probes live where the seed lives**: in the staging and dev images, **absent from prod by construction** (no environment switch; the QC5 gate checks they are absent from prod, like `oliva-seed`). **D1** (the backend trusts `X-Forwarded-For` only from the gateway's private network): an executable `oliva-probe client-ip <peer> <xff>` printing the client address the framework resolves; an exec, because no request inside a Docker network can come from a public address. **D2** (SIGTERM lets a request in flight finish): `GET /_oliva/slow?ms=N`, answered by the real server after N ms; the gateway never routes `/_oliva` to the backend. For the default both are Oliva's files under `backend/frankenphp/`, copied only into the staging and dev stages, never the app's `src/` or `public/` in the repository. For a replacement, **recommended**: present, the clause is tested; absent, "declared, not tested" on every run. Conformance runs them against the `--staging` image it already takes, and they become PASS/FAIL instead of DECLARED. Measured: D1 spike (step 0) and D2-1/D2-2. **Two warnings so neither limit is silent:** (a) D1 boots the kernel and skips `public/index.php`; the default's tools warn when `public/index.php` calls `setTrustedProxies` itself ("D1 does not see that code"), and the contract says a probe tests only the path it exercises. (b) D2 is measured on staging and assumes the same server as prod (true for the default, whose staging is built from prod, and for the QC3 scaffold, whose stages are aliases of `app`); conformance compares the `ENTRYPOINT`/`CMD` of the prod and staging images and, when they differ, says on every run that D2 may not hold in prod |
| QC8 (2026-11-27) | Oliva's overlays and the dev override under a custom backend | **(1) `init --backend=custom` writes a clean dev override** for the backend-image services: no PHP bind mounts, no `user:`, no FrankenPHP variables, `target: dev` kept, and **explanations in the file itself**: why the PHP mounts are gone, how to mount the app's own source for hot reload, and what is lost without it. A rule for the whole phase: everything `init` writes explains itself (the override, the Dockerfile, the card). **(2) Two layers against broken bind mounts.** (a) Structural: every bind mount in Oliva's compose files (the dev override, prod, staging) is written in the long syntax with `bind: create_host_path: false`, so even a plain `docker compose up`, outside every Oliva script, fails loudly instead of creating a root-owned directory (B14–B16); the implementation proves a fresh clone + `env init` + `up` still works (no mount may rely on Docker creating its source). (b) A slot-neutral guard, `bind_guard`, in `doctor`, `verify` and the deploys: a missing source of an active service, or one that is a root-owned directory with no file at any depth (Docker-made), is an error with its cause and fix. It catches what (a) cannot: short-syntax mounts the app adds itself, and damage already done. It protects default apps too. `sync.sh` also says so when a merge touches the backend blocks of a custom app's override. Proven B0–B13. **(3) Prod and staging overlays stay** (O4/O5: harmless); the contract states what every backend-image service receives: `APP_ENV`, the JWT keys read-only at `/app/config/jwt` (so a custom image keeps nothing there), `supercronic` under `cron`. Moving the JWT mount would break default apps for an unmeasured risk. **(4) Every service receiving the whole `.env`** (the custom backend gets Symfony secrets it does not use; the default has the same shape) goes to the friction log, not this phase |
| QC9 (2026-11-27) | The proof and the release | **A control backend that is not lost**: `tests/custom-backend/` in Oliva's repository, a project path (in `project-paths.txt`, never reaches an app): a Python backend honouring the whole contract (`/health`, `/api`, a real idempotent and concurrency-safe `oliva-migrate` against Postgres, `oliva-seed` and `oliva-test` in staging/dev, `oliva-probe client-ip`, `/_oliva/slow`, draining on SIGTERM, a filled card). **A new CI job, `custom-backend`**: on every push, an app born with `init --backend=custom` gets the control backend and runs `verify` and `conformance` (none of the maintainer's apps uses a custom backend: without it the support rots unnoticed). **End to end, by the real path**: E1 birth, E2 fill, E3 `verify`/`doctor`, E4 `conformance`, E5 prod and staging deploys in the shared-infra simulation (the real `deploy.sh`, the gate before `down`, the staging seed), E6 sync from a later simulated Oliva that changes the backend and moves a file out of it, E7 a default app unchanged, **E8 rehearsal on throwaway copies of the three apps** (sync to 1.13.0 + `verify`: `create_host_path: false`, `bind_guard` and the gate can hit an app's own mounts). Plus every new guard's negative controls on the final code, the phase-3 probe re-run (Q5), the whole battery repeated with the final version after each round of fixes, and the QC5 gate watch reviewed before release. **Release 1.13.0** (minor): labelled actions expected for default apps (`[merge]` the override in long syntax; `[local, guard: bind-mounts]`); `verify`'s `phpunit` becomes `tests`, and `OLIVA_VERIFY_SKIP`/`OLIVA_CI_SKIP` keep accepting `phpunit`. **Order**: branch `feat/backend-slot-c`, one commit per step, each with its proof: state + card + `init`; slot rule; gate + `bind_guard` + `env check` + declarations; slot-aware `verify`/`doctor`/CI + `oliva-test`; probes; override; contract and docs; the proof, then the release. Runbook: `E-backend-slot-runbook-c.md` |
| QC10 (2026-11-27) | The realtime relay under a custom backend (found in step 6) | **(b): the relay gets a profile of its own, `realtime-relay`**; `realtime` is the hub alone. Why not (a), a no-op `oliva-relay` in custom images: it would be a stopgap written into the contract and copied into every custom Dockerfile, to be taken out again by the `absent` work; the split is what `absent` needs anyway (a hub with no relay, or neither), so it is not done twice. Cost, stated: one line of compose, the realtime guard (a default app publishing through the bus needs both profiles; a relay with no hub is an error for any backend), `init --demo` and CI turn on both, and default apps that use realtime get **a labelled upgrade action with a guard** (without the guard their relay would stop in silence and updates pile up) |

### QC4 measurements (2026-11-27)

Throwaway apps born with `./oliva init` from `release` at a tag; a custom one deletes `backend/`
and `docs/examples/`, adds a one-stage Dockerfile, its own `backend/app.py`, a gitignored local
file, and `backend=custom`. Then the app's own `scripts/oliva/sync.sh start <ref>`, with or
without the prototype.

| # | App | Sync | Result |
|---|---|---|---|
| M1 | custom, born 1.12.0 | **today's** `sync.sh` → 1.12.1 (negative control) | 5 conflicts (`backend/Dockerfile` UU; `composer.json`, `composer.lock`, `messenger.yaml`, `20-app.dev.ini` modify/delete), **`dev-cache-heal.php` added in silence**, and a false drift on four backend files |
| M2 | custom, born 1.12.0 | prototype → 1.12.1 | 0 conflicts; `backend/` and `docs/examples/` identical to the app's; no PHP file back; the gitignored file and the app's code survive; everything else equals 1.12.1; the block lists the 6 upstream changes not applied |
| M3 | custom, born 1.12.0 | prototype → an upstream that only **adds** a backend file and edits the gateway (clean merge) | the added file removed and folded into the merge commit; the gateway change in; same checks green |
| M4 | **default**, born 1.12.0 | prototype → 1.12.1 (positive control) | the rule does not fire: every backend change arrives (`dev-cache-heal.php` included); everything equals 1.12.1 |
| M5 | custom, born 1.10.0 and 1.11.0 | prototype → 1.12.1 (long jumps) | **first run found a gap**: `scripts/oliva/known-public-secrets.sha256` left as a rename/delete conflict, because phase B moved it out of `backend/frankenphp/`. With the "moved out of a replaced slot" resolution: 0 conflicts and every check green, both jumps |
| M6 | custom, after M2 | `sync.sh locks` | `SKIP composer (backend=custom…)`, yarn regenerated, rc 0. Cosmetic: it still prints "composer: sin cambios de Oliva" after the SKIP; fix when implementing |

Implementation notes for C2: remove only the files the merge added (index after the merge
minus the pre-merge tree), never `git ls-files --others` (it lists ignored files: a local
`.env` would go); prune the directories left empty; the "merge completo" message must name
replaced slots too.

### QC5 measurements (2026-11-27): the pre-`down` image gate, prototyped

A prototype gate (scratch) tests the image about to be deployed, after the build and before
`down` (possible since X21): every `command` of the enabled backend-image services exists and is
executable, `oliva-seed` absent from prod and present in staging, checked with `docker create` +
`docker cp` over the image's `PATH` (nothing runs, no shell needed); then the image starts alone on
an internal network with no database, `GET /health` must answer 200 `application/json`, and
`docker stop -t 10` must not end in SIGKILL.

| # | Image | Expected | Result |
|---|---|---|---|
| G1 | custom (Python), prod | pass | PASS, 2 s |
| G2 | custom, staging | pass | PASS, 3 s |
| G3 | `/health` missing (404) | fail health | FAIL health (31 s: the start bound) |
| G4 | `/health` that needs the database | fail health | FAIL health |
| G5 | `/health` answering HTML | fail health | FAIL health |
| G6 | server that ignores SIGTERM | fail signals | FAIL signals (killed after 10 s) |
| G7 | `oliva-migrate` absent | fail exec | FAIL exec |
| G8 | `oliva-migrate` not executable | fail exec | FAIL exec |
| G9 | `oliva-seed` in prod | fail seed | FAIL seed |
| G10 | staging without `oliva-seed` | fail seed | FAIL seed |
| G11 | `queues` on, image without `oliva-consume` | fail exec | FAIL exec |
| G12 | `FROM scratch`, no shell | exec check works | PASS exec, PASS seed |
| G13 | **default** prod, env as Compose resolves it, with `oliva-consume`, `oliva-relay`, `supercronic` | pass | PASS, **3 s** |
| G14 | **default** staging | pass | PASS, 2 s |
| G15 | default prod with no env | fail (the image refuses empty secrets) | FAIL health, its refusal shown |

Found while testing: (1) **a false negative of the prototype**: the env built by concatenating
`.env` and `.env.backend` broke the default (`docker run --env-file` keeps `""` literally and does
not apply Compose's precedence; Caddy failed on `CADDY_GLOBAL_OPTIONS`). The gate must use the
environment **as Compose resolves it** (what `env check` already reads), never the files. (2) The
`/health` failure message must name the cause it saw (404, wrong content type, no answer), not
always "the database". (3) In a prod deploy every backend-image service shares one image, so the
gate runs once; the executables to check come from the resolved `command:` of the enabled
services. (4) The suite's probe is the app's own gateway image, built in the same deploy: the gate
can use it too, with no extra pull.

### QC7 measurements (2026-11-27): draining a request in flight on SIGTERM

The default's `prod` image alone on an internal network, the environment as Compose resolves
it, a PHP file that sleeps N ms mounted for the test only (`/app/public/slow.php`, served by the
worker-mode server like any other file); a 5 s request, SIGTERM (`docker stop -t 10`) 1 s later.

| # | Server | Result |
|---|---|---|
| D2-1 | default `prod` (FrankenPHP, worker mode) | **drains**: stop took 4353 ms, exit 0; the request completed `200` with its body |
| D2-2 | negative control: a server that exits at once on SIGTERM | stop 148 ms; the request **cut** (`error getting response`): detected |

With the trusted-proxy spike (step 0), both declared clauses can be tested from outside on the
default, each with a negative control that fails.

### QC8 measurements (2026-11-27): Oliva's overlays and the dev override with a non-PHP backend

A throwaway copy of `main` (1.12.1) with `backend/` replaced by a Python backend (code in
`backend/src/`, `oliva-migrate`, `oliva-seed` in staging, its own `HEALTHCHECK`, one-stage scaffold).

| # | Stack | Result |
|---|---|---|
| O1 | dev (`docker compose up --wait`, the override applies) | **works**: migrate exit 0, backend healthy, `/health` and `/api` through the gateway answer from the Python server (its `backend/src` happens to be mounted, which gave it hot reload by accident) |
| O2 | same, the host's `backend/` afterwards | **silent damage: Docker created 14 root-owned directories** in the app's tree, one per bind-mount source that no longer exists: `backend/.env`, `config/`, `config/jwt/`, `migrations/`, `public/`, `tests/`, `var/`, `phpunit.dist.xml`, `frankenphp/Caddyfile`, `frankenphp/worker.dev.Caddyfile`, `frankenphp/conf.d/20-app.dev.ini`, `frankenphp/dev-cache-heal.php`… as **directories**. Git does not see them (empty); the user cannot remove them without root; the container sees empty directories at `/app/.env`, `/app/config`, `/app/public`… |
| O3 | dev, the image ships `/app/public/index.html` | **shadowed**: present in the image, `/app/public` empty in the container. Dev silently differs from prod |
| O4 | prod (`docker-compose.yml` + `docker-compose.prod.yml`, no override) | **works**: backend healthy, `/health` through the gateway (`:80`, prod publishes 80 fixed) answers from the Python server; `/app/public/index.html` present; no new root directory on the host |
| O5 | prod, what the overlays give the custom backend | one mount, `./secrets/jwt → /app/config/jwt (ro)` (the default's lexik path): harmless unless the custom image keeps files there. `APP_ENV`. The whole `.env` as environment (`APP_SECRET`, `JWT_PASSPHRASE`, Mercure keys, `CADDY_*`, `SERVER_NAME`): unused, but more than it needs. Under `cron`/`queues`, `supercronic`/`oliva-consume` (the QC5 gate demands them) |

### QC8 measurements, part 2 (2026-11-27): the bind-mount guard, prototyped

`bind_guard COMPOSE…` (scratch prototype, awk over the resolved `config`, no `jq`: the deploys do
not depend on it): every `type: bind` source of the active services must exist; one that exists
but is a root-owned directory with no file at any depth (and nothing of anyone else's inside) is
reported as made by Docker. A parser that reads nothing always passes, so its count of bind mounts
was checked against `jq` on the same config first.

| # | Case | Expected | Result |
|---|---|---|---|
| B0 | parser vs `jq`, Oliva's dev / dev all profiles / prod / prod all profiles | equal counts | 26/26, 37/37, 2/2, 4/4 |
| B1–B4 | those four default stacks | pass | PASS ×4 |
| B5 | custom app with Oliva's PHP override (N1) | fail, every missing source | FAIL, 15 mounts named (backend 11, migrate 4) |
| B6 | default app that deleted `phpunit.dist.xml` | fail, that one | FAIL, only that one |
| B7 | custom app, override without the PHP mounts (its own `backend/src` kept) | pass | PASS |
| B8 | prod stack without `secrets/jwt` | fail | FAIL |
| B9 / B10 | a missing source with spaces in its path / the same, created | fail / pass | FAIL / PASS |
| B11 | the damage already done: Docker-made root directories present (sources "exist") | fail, named as Docker-made | **first run: 13 of 15** (`backend/config` missed: it held the Docker-made `config/jwt/`, so it was not "empty"). Criterion changed to "no file at any depth, all root's": **15 of 15** |
| B12 | control: an empty directory owned by the user | pass | PASS (first run contaminated by B6's deletion, rerun clean) |
| B13 | control: a root-owned directory holding a file (data a container wrote) | pass | PASS |
| B14 | **structural**: long syntax with `bind: create_host_path: false`, source missing | `up` fails, nothing created | `invalid mount config … bind source path does not exist`, rc 1, nothing on the host |
| B15 | control: the short syntax used today, source missing | — | `up` rc 0, **a root-owned directory created**, no word |
| B16 | long syntax `false`, source present | up | rc 0 |

## Phase C results

**Step 0 (2026-11-27).** Branch `feat/backend-slot-c`. PF1 (four stacks pass after `env init`), PF3
(birth after the cut) and PF5 (lint rejects a `slot:` part) re-run: unchanged. `./oliva verify`
baseline: 16 PASS, `ci-build` SKIP (no extensions).

**Step 1 — the state, the card, the birth (2026-11-27).** `./oliva init --backend=default|custom`
(`scripts/oliva/init.sh`): a custom birth removes `backend/` and `docs/examples/*.php.example`, writes
`backend/Dockerfile` (one `app` stage that fails until filled, aliases `prod`/`staging`/`dev`) and
`backend/CONTRACT.md` from `scripts/oliva/templates/backend-custom/`, a `.env.backend` without the
FrankenPHP/Caddy variables, `backend=custom` in the marker, and prints the price. `env init` under
custom leaves out Oliva's `backend` manifest rows (`OLIVA_MANIFEST_SKIP_SLOTS`, the app's own manifest
read whole) and the JWT pair, and creates the empty `secrets/jwt/` (PF2, confirmed). The card parser
`oliva_card_read` (`scripts/lib/backend-slot.sh`): 14 clauses (5 mandatory, 6 recommended, 3
declared) and 3 declarations, strict, CRLF tolerated. `--adopt --backend=custom` declares only.
Test: `tests/init-custom.sh` (project path), births in clones of this checkout cut like `release`:
**33 assertions, all PASS, 5 s**.

| # | Case | Result |
|---|---|---|
| C1-1 | custom birth | `backend/` = scaffold only, no PHP/composer file outside `scripts/`, `.env.backend` clean, `secrets/jwt/` empty, no JWT pair, `APP_SECRET`/`JWT_PASSPHRASE` not generated while realtime and database secrets are, the price and the next steps printed, all committed, the card reads 14 + 3 pending, the unfilled build fails with the scaffold's message |
| C1-2 | only `app` filled (busybox control) | `prod` has `oliva-migrate` and no `oliva-seed`; `staging` and `dev` both (QC3 measured again on the real template) |
| C1-3 | 💥 card: `Status: finished`, a heading renamed, a declaration `maybe`, a declaration line deleted, the card deleted | each an error naming the line or the clause; the missing card says how to restore it |
| C1-4 | card with CRLF / a clause marked done | read / read as done |
| C1-5 | 💥 `--demo --backend=custom`, `--backend=python`, declaring custom on a default backend | refused, saying why, nothing written |
| C1-6 | `--backend=default` and a plain birth | as before 1.13.0: the default backend, the JWT pair, generated secrets, no price text |
| C1-7 | `--adopt --backend=custom` on a backend replaced by hand; again | declared (marker line, card, nothing deleted, committed, price shown); the second time "already declared". **First run failed:** the declaration ran before `render` was defined, and wrote the marker line before the card, so the crash left a half-declaration. Moved after the helpers, card first and marker line last |

Regressions: `tests/sync-slot-rule.sh` 44/44 again; `./oliva env check` on Oliva unchanged; CI's
`shell-pipes` check passes.

**Step 2 — the slot rule (2026-11-27).** `scripts/oliva/slot-paths.txt`; `scripts/lib/backend-slot.sh`
(self-contained: `oliva_slot`, `oliva_slot_states`, `oliva_slot_names`; any value other than
`custom`/none is an error, never the default); `sync.sh` (`apply_slot_rule` after the identity rule,
"moved out of a replaced slot", drift and the dependencies line leave the slot out, `locks` skips
composer, the state is validated **before** the merge); `upgrade-guards.sh` (`slot: <slot>=default|custom`
in labels: lint, pending filter); the notes `sync` shows mark an action for another state. Test:
`tests/sync-slot-rule.sh` (project path), apps born from the release tags with this checkout's sync
machinery copied in, the real `sync.sh start`: **43 assertions, all PASS, 17 s** (S1–S8: 39, S9: 4; the step's commit message says 44, a miscount of the `check` calls in the source, some of which run in a loop; S10 added in step 3 makes 45).

| # | Scenario | Result |
|---|---|---|
| C2-1 | negative control, 1.12.0's `sync.sh` (M1) | conflicts in `backend/`, `dev-cache-heal.php` added in silence: reproduced |
| C2-2 | custom 1.12.0 → 1.12.1 (M2) | 13 checks PASS: no conflict, `backend/` identical, ignored file and own code survive, the rest equals 1.12.1, block, message, drift, dependencies line, `locks` (SKIP composer, no "sin cambios" after it) |
| C2-3 | clean merge, Oliva only adds a backend file (M3) | PASS ×6, the merge commit amended clean |
| C2-4 | default app (M4) | PASS ×4: the rule does not fire. **First run: one FAIL that was the test's** (init removes the live demo, so a default app always differs from `release` on `LiveController.php`); the assertion now excludes that file |
| C2-5 | custom 1.10.0 → 1.12.1 (M5) | PASS ×4, the moved file taken from Oliva |
| C2-6 | 💥 add/add in `backend/` | the app keeps its own file |
| C2-7 | 💥 `backend=python` in `.oliva-app` | refused before merging, the line named. **Found while writing the test:** the first version validated the state after the merge, which would have left the repository mid-merge; the check moved before it |
| C2-8 | labels: lint accepts `slot: backend=default\|custom`; 💥 `backend=bogus` and 💥 an unknown slot rejected; pending: a default-only action is not pending in a custom app and is in a default one, and vice versa | PASS ×6 |
| C2-9 | the notes: a default-only step shown **and marked** in a custom app, unmarked in a default app; a general step unmarked in both | PASS ×4 |

Regressions: CI's `shell-pipes` check passes; in Oliva's repository `oliva_slot_states` is
`backend=default`, `sync.sh pending` and `doctor` unchanged.

**Step 5 — env check, declarations, card severities (2026-11-27).** `env check` under custom: Oliva's
`backend` manifest rows left out, the backend announced as `custom` in full and quiet mode, the
Symfony checks (JWT pair, trusted hosts, trusted headers) only for the default; the app's own
`env.manifest` still checked. The QC1 hybrid warning. `queue_guard`/`realtime_guard` read the card's
declarations under custom (`Uses queues: yes` becomes one asynchronous transport on the backend's
`RABBITMQ_DSN`, so the existing checks apply unchanged: no worker, shared vhost, staging on
production's queues). `backend_card_guard` (`scripts/lib/backend-slot.sh`): an unreadable card is an
error, pending clauses warn (mandatory named, recommended and declared summarised), and
`Runs scheduled tasks`. Wired into `verify` (step `app`), `doctor` (app section) and both deploys
(before `build`). **As decided in QC5, `Runs scheduled tasks: yes` with `cron` off is an error**,
while the default's crontab-with-cron-off stays a warning (`cron-guard.sh`): the default infers
from a file, the custom backend declared it. Test: `tests/custom-guards.sh` (project path):
**31 assertions, all PASS, 7 s**.

| # | Case | Result |
|---|---|---|
| C5-1 | `env check`, custom: Oliva's placeholders left in `.env`, `secrets/jwt/` empty | rc 0, the backend announced (full and quiet), no JWT error |
| C5-2 | 💥 a placeholder in the app's OWN backend secret (`env.manifest`); then `env init` | error naming it; generated, then passes |
| C5-3 | default: unchanged; 💥 no JWT pair | passes; still the error |
| C5-4 | hybrid: gateway upstream elsewhere with the default backend in the stack / upstream `backend:80` | warning naming the migrations, rc 0 / nothing |
| C5-5 | queues: pending / 💥 yes + profile off / yes + on / 💥 yes on the external broker's default vhost (shared infra) / no + on | warns / QUEUES WITH NO CONSUMER naming the card / passes / SHARED VHOST / inconsistency warned |
| C5-6 | realtime: pending / 💥 yes + off / yes + on / no + on | warns / REALTIME DECLARED WITH NO HUB / passes / warned |
| C5-7 | scheduled tasks: pending / 💥 yes + `cron` off / yes + on / no + on; every mandatory clause done | warns / SCHEDULED TASKS DECLARED WITH NO SCHEDULER / passes / warned; no mandatory warning |
| C5-8 | 💥 the card deleted: the three guards; `verify` (only `app`); `doctor` | all error; `app` FAIL; doctor shows `backend=custom` and the reader's error |
| C5-9 | 💥 a real `deploy.sh` with the card deleted | aborted before `build`, **because of the card**. **First version of this assertion passed for any abort**: hardened to demand the card's message, it showed the abort came from the queue guard with a vague "cannot be read"; the queue and realtime guards now print the reader's own error (missing, and how to restore it) |
| C5-10 | regressions: a default app's three guards; Oliva itself (the demo) with `realtime` off | silent; REALTIME USED WITH NO HUB, as before |

Regressions: `sync-slot-rule` 45, `init-custom` 35, `bind-mounts` 34, `image-gate` 21, all PASS;
`./oliva verify` on Oliva 18 PASS; `shell-pipes` passes.

**Step 6 — slot-aware verify, doctor, CI; `oliva-test`; the verdict (2026-11-27).** `verify`: a `WARN`
result (set by the step, never inferred from an exit code: PHPUnit exits 2 on errors), PHP steps
`SKIP <step> (backend=custom: outside Oliva's net)` with a closing line naming them, `health` and
`mercure` from the gateway container (the hub's own key, the backend's resolved `MERCURE_URL`),
`migrations` per backend, `tests` running `oliva-test` (absent: WARN; the runtime's "executable file
not found" message decides, so an `oliva-test` that exists and fails with 127 is a FAIL),
`OLIVA_VERIFY_SKIP=phpunit` still skipping it, a `conformance` step for custom. The default's
`oliva-test` (`backend/frankenphp/test.sh`, dev stage) replaces `scripts/lib/test-db.sh`.
`conformance.sh` writes `.oliva/conformance-state` (verdict, image ID, one line per assertion),
read by `oliva_conformance_status` (`backend-slot.sh`) in `verify` and `doctor`. `doctor`: SKIPs for
custom, the UID from `/proc/<pid>` for both, the verdict line. `ci.yml`: a `Backend slot` step in
four jobs (an unknown value fails the job), PHP steps for the default only, a notice listing what a
custom run skipped, `oliva-test` for both, hadolint non-blocking on a custom `backend/Dockerfile`.
Test: `tests/verify-slot.sh` (project path), full `verify` runs on a default and a custom app:
**72 assertions, all PASS, 272 s**; actionlint clean.

**What this step's tests found, beyond the plan:**

| # | Finding | What was done |
|---|---|---|
| C6-F1 | **The verdict could never apply to the deployed image.** `./oliva conformance` (no argument) built prod with `docker buildx build`, `verify` and the deploys with `docker compose build`; Compose labels its images and the labels change the ID (measured: different IDs, same Dockerfile and target). `verify` would have said "not tested for this image" forever | conformance builds prod through Compose: same ID, measured (V11) |
| C6-F2 | `verify`'s gate with `--profile '*'` demanded `oliva-consume`, `oliva-relay`, `supercronic` of a custom image that uses none of them | custom: the profiles this checkout turns on, like the deploys; the default keeps `'*'` (its image carries them all) |
| C6-F3 | **A custom image without `HEALTHCHECK` fails after `down`**: `worker` and `realtime-relay` wait for `service_healthy`; `up` failed with "has no healthcheck configured" (measured). The gate did not look | the gate requires a `HEALTHCHECK` on the backend image and **runs it once** inside the container (catches one that calls a tool the image lacks); the scaffold and the card say so. It enforces the Server clause ("`/health` is the backend's healthcheck"). G21 (none), G22 (calls `curl`, absent) |
| C6-F4 | **The relay under a custom backend**: the `realtime` profile starts the hub AND `realtime-relay`, which runs `oliva-relay` from the backend image; a custom backend that publishes straight to `MERCURE_URL` has none, and the card said it was needed only "if it publishes through a queue" | QC10, decided (b): step 6b |
| C6-F5 | The CI slot step read `backend=python` as the default, silently (the scripts refuse it) | an unknown value fails the job, naming `.oliva-app` |
| C6-F6 | Pre-existing (1.9.0): `verify` reads `GATEWAY_PORT` from the shell, not `.env` | friction X23, **fixed in this phase at the maintainer's request**: `gw_base` asks Compose (`docker compose port gateway 80`). Negative control: the old `verify` (from `main`) PASSED `gateway` with the app's own gateway stopped (it tested the other app on `:80`); the new one FAILS, and PASSES on `localhost:18110` once the gateway is back; twice in a row |

| # | Case | Result |
|---|---|---|
| C6-1 | V1 default app, full `verify` (realtime on) | every step PASS (`tests` = PHPUnit through `oliva-test`, `mercure` published from the gateway), `ci-build` SKIP for its usual reason, no `phpunit` step, no conformance step, no custom line |
| C6-2 | V2 💥 a failing test / a test that errors (PHPUnit 2) / `OLIVA_VERIFY_SKIP=phpunit` | FAIL / FAIL (not WARN) / SKIP |
| C6-3 | V3 💥 backend stopped (health) / wrong `MERCURE_URL` / hub stopped; then the hub back | FAIL "no answer" / FAIL naming the URL / not PASS; PASS again (not flaky) |
| C6-4 | V11 `./oliva conformance` on the default | CONFORMANT; state written (verdict, `image_id`, `K3=PASS`, `D1=DECLARED`); the same image ID as `verify`'s |
| C6-5 | V5 custom app, full `verify` | rc 0; 11 steps PASS, 6 SKIP with the custom reason, `mercure` SKIP (realtime off), `tests` WARN, `conformance` WARN; the closing line names the 6 |
| C6-6 | V6 custom `oliva-test` passes / 💥 fails / 💥 exists and exits 127 inside | PASS / FAIL / FAIL, not "no tests declared" |
| C6-7 | V7 custom with the hub / 💥 hub stopped | `mercure` PASS from the gateway / not PASS |
| C6-8 | V9 custom 💥 no `/health` | FAIL, the 404 named |
| C6-9 | V8 the verdict: conformant / 💥 not conformant (K3) / 💥 conformant on another image / incomplete / 💥 unreadable | PASS / FAIL naming K3 / WARN / WARN / WARN, never PASS |
| C6-10 | V10 doctor, custom | `backend=custom`, pending clauses, the verdict line; 4 SKIPs; UID from `/proc` with the custom note, no `HOST_UID` advice |
| C6-11 | V12 doctor, default | "backend corre como tu UID (1000)" from `/proc`; Doctrine status; no custom line |
| C6-12 | CI slot step, emulated: no marker / `custom` / `default` / 💥 `python` | false / true / false / the job fails, naming the file |
| C6-13 | regressions: `image-gate` 23 cases (G21, G22 new), `sync-slot-rule` 45, `init-custom` 35, `bind-mounts` 34, `custom-guards` 31; `verify` and `doctor` on Oliva; `shell-pipes`; actionlint | all PASS |

**Step 6b — the relay's own profile (QC10, 2026-11-27).** `realtime-relay` behind the profile
`realtime-relay` (`docker-compose.yml`); `realtime_guard`: a default app publishing through the bus
with the hub but no relay → REALTIME WITH NO RELAY (the upgrade guard), a relay with no hub → RELAY
WITH NO HUB (any backend), a custom backend with `Publishes realtime: yes` needs the hub only;
`init --demo` adds both profiles (each one if missing); CI's tests job and prod-config turn on both;
the card, the custom override template and comments updated. Test additions: `custom-guards` 37
(+6), `init-custom` 37 (+2).

| # | Case | Result |
|---|---|---|
| C6b-1 | **Oliva's own checkout as an app being upgraded**: `.env` with `COMPOSE_PROFILES=realtime` (the demo publishes through the bus) | `realtime_guard` rc 1, REALTIME WITH NO RELAY, the fix named; after the upgrade action (`realtime,realtime-relay` in the local `.env`) rc 0, both services resolve |
| C6b-2 | Oliva (demo): no profile / hub only / both / 💥 relay only; `realtime` alone no longer resolves the relay | NO HUB / NO RELAY / passes / RELAY WITH NO HUB; 0 and 1 relay services |
| C6b-3 | custom: `Publishes realtime: yes` with the hub only / 💥 relay without hub | passes, no relay asked, none resolved / RELAY WITH NO HUB |
| C6b-4 | `init --demo` | `COMPOSE_PROFILES=realtime,realtime-relay`, both services resolve |
| C6b-5 | `tests/verify-slot.sh` (the default app on both profiles, the custom on the hub only), `./oliva verify` on Oliva (hub and relay running), `bind-mounts`, `sync-slot-rule` | 72, 18 PASS, 34, 45: all PASS; actionlint clean |

**Step 7 — the probes D1 and D2 (2026-11-27).** The default: `backend/frankenphp/probe.php` + `probe.sh`
(`oliva-probe client-ip <peer> <xff>`: boots `App\Kernel`, prints the client address Symfony
resolves) and `slow.php` (`GET /_oliva/slow?ms=N`), copied into the `dev` and `staging` stages only;
the backend Caddyfile maps `/_oliva/slow` to that file (in prod the file does not exist and Symfony
answers 404, which the image gate checks). `conformance.sh`: D1 runs the probe with the staging image
(private peer → the header's address, public peer → the peer's own), D2 starts the staging image as a
server (`staging-server`, profile `probes` in the harness), sends a 5 s request and SIGTERMs it 1 s
later; a probe that is offered and fails is a mandatory failure, an absent one is "declared, not
tested"; the two warnings `D1x` (`public/index.php` sets trusted proxies itself) and `D2x` (prod and
staging start different commands). Test: `tests/probes.sh` (project path): **14 assertions, all PASS,
537 s**.

| # | Case | Result |
|---|---|---|
| C7-0 | measured before wiring: D1 in the default staging image / prod; D2 route | `6.6.6.6` from the private peer, `8.8.8.8` from the public one; absent from prod (127). **`/_oliva/slow` answered 404**: the backend Caddyfile rewrites every non-file path to Symfony's `index.php`, and a directory is not a file. Fixed with an explicit `rewrite /_oliva/slow /_oliva/slow.php`: staging 200 after the wait, prod 404, `/health` unchanged in both |
| C7-1 | P1 the default, no argument | CONFORMANT, D1 PASS, D2 PASS (the 5 s request completed across SIGTERM), no warning; the state carries `D1=PASS`, `D2=PASS` |
| C7-2 | P2/P3 💥 the default's staging with `SYMFONY_TRUSTED_PROXIES=0.0.0.0/0` / `127.0.0.1/32` | D1 FAIL "PUBLIC peer … anyone can choose their IP", NOT CONFORMANT / D1 FAIL "the gateway is not trusted" |
| C7-3 | P4 💥 `setTrustedProxies` added to `public/index.php` | WARN D1x |
| C7-4 | P5 a Python replacement with correct probes | D1 PASS, D2 PASS. **First run: D2 FAILED, and it was right**: the "good" fixture did not drain (Python 3.7+'s `ThreadingHTTPServer` uses daemon threads, the process died with the request); the fixture now stops accepting and joins its request threads |
| C7-5 | P6 💥 a server that exits at once on SIGTERM / P7 💥 a probe that always believes the header | D2 FAIL, the request cut / D1 FAIL, public forgery |
| C7-6 | P8 no probe, no endpoint | D1 and D2 DECLARED "not tested", never PASS |
| C7-7 | P9 💥 staging starting another command | WARN D2x. **First run: the warning was printed glued to the previous line** (the failed request's output had no trailing newline), so it was hard to read and the assertion missed it; the output now ends its lines |

Regressions: `image-gate` 23 (the fixture now drains on SIGTERM), `verify-slot` 72 (its V11 now expects
`D1=PASS`, `D2=PASS` in the default's verdict), `shell-pipes`: all PASS. CI's conformance job gives the
staging image, so D1 and D2 run there for the default on every push.

**Step 8 — the control backend and its CI job (2026-11-27).** `tests/custom-backend/backend/`: Python and
`psql`, no framework, the whole contract (a real `oliva-migrate` under an advisory lock that fails at
once on bad credentials, `oliva-seed` that replaces, `oliva-test`, `oliva-probe`, `/_oliva/slow` only
where a file the staging and dev images carry exists, draining, `HEALTHCHECK`, request logs, the error
envelope, a trusted-hosts check), its card filled (14 done, 3 `no`). `tests/custom-backend/ci.sh`: the
path as CI runs it and as a person runs it (an app born from the checkout cut like `release`,
`init --backend=custom`, the fixture copied **from the original checkout** with a guard for PF3's
trap, `conformance`, then `verify` whose conformance step must PASS). CI job `custom-backend` runs that
script, and says "not Oliva's own repository" in an app. `tests/custom-backend/negatives.sh`: the
control broken one clause at a time.

| # | Case | Result |
|---|---|---|
| C8-1 | the path, locally, as CI runs it | rc 0, 114 s: CONFORMANT, every K and D1, D2 PASS (K5: unreachable 61 s, wrong password 0 s); `verify`: 13 PASS, 7 SKIP with their reason, `conformance` PASS for the image it built. **First run stopped at the PF3 guard**, rightly so: it demanded an executable `oliva-migrate`, and the fixture's was not (`COPY --chmod` makes it so in the image): the guard now demands the file, the scripts got their bit |
| C8-2 | 💥 nine breaks: `/health` renamed, migrate not idempotent, seed that adds, seed in prod, SIGTERM ignored, a server that drops requests on SIGTERM, a probe that believes every header, no `HEALTHCHECK`, a failing test; and the fixture missing (PF3) | each caught where expected (conformance for the contract's clauses, verify for the gate and the tests; the missing fixture before either). **First run: "migrate not idempotent" was NOT caught** — the control's own `oliva-migrate` ran `psql` under `set -u` without `-e`, so a failing second run printed "schema current" and exited 0: a silent failure in the control itself, which its negative control exposed. Fixed (`psql … || exit 1`); caught by K3 ("exited 0, then 1 on the second run"). **The full battery repeated on the final control: all ten caught where expected** |
| C8-3 | a shallow clone (what `actions/checkout` makes) cloned again | works: no `fetch-depth: 0` needed |

**A limit the suite keeps, now with an example:** a migrate that swallows its own errors and leaves the
database unchanged passes K3 and K4 (it looks idempotent). The suite cannot put a failing migration into
an image it did not build; the contract asks for "non-zero on any failure", and only the backend can
honour it.

**Step 9 — the contract and the docs (2026-11-27).** `docs/oliva/backend-contract.md`: the clauses
table (the `HEALTHCHECK` in Server, the image gate as a check, the seed with nothing to seed, Tests and
Probes as recommended clauses, D1 and D2 as the checks of the two declared clauses), what the overlays
give every backend-image service, D1's and D2's limits, the queue/scheduler/realtime declarations, the
relay's own profile, the combinations table, the suite's verdict and Compose-built prod image, and two
new sections: "Your own backend" (the price, the path, `--adopt` as a declaration) and "What Oliva does
not see". `docs/oliva/agent-guide.md` (custom backend and what 1.13.0 changed for every backend; realtime's
two profiles; CI), `docs/oliva/qa-y-staging.md` (verify's steps), `docs/oliva/UPGRADING.md` `## 1.13.0 —
unreleased` with four labelled actions (lint passes), `docs/roadmap.md`, `README.md`, friction X24 (every
backend-image service receives the whole `.env`). A custom birth's README shows its own commands instead
of `bin/console` (`init-custom` 38).

**Step 3 — bind mounts (2026-11-27).** Every bind mount of Oliva's compose files (37 in the dev
override, 4 in prod) in the long syntax with `bind: { create_host_path: false }`. `bind_guard`
(`scripts/lib/bind-guard.sh`, self-contained) in `verify` (step `mounts`, static, before `up`),
`doctor` ("bind mounts (dev)") and both deploys (before `build`, aborts). A custom birth writes its
own dev override: every service not built from `backend/Dockerfile` copied from Oliva's override as
it is, and the backend-image services from `scripts/oliva/templates/backend-custom/override-backend.yml.tpl`,
which explains itself (no PHP mounts, no `user:`, `target: dev`, how to mount the source for hot
reload in the long syntax and why). **A departure from the runbook, with its reason:** the runbook
asked to derive the custom blocks by deleting lines from the default's; they would have kept
comments about Symfony, so the backend blocks come from a template, and the one-source-of-truth
concern (the frontend, gateway, database blocks drifting) is met by copying those verbatim at birth.
`sync.sh` prints a notice when a merge changes the override in a custom app. Test:
`tests/bind-mounts.sh` (project path): **34 assertions, all PASS, 15 s**.

| # | Case | Result |
|---|---|---|
| C3-1 | the conversion: resolved config before and after, four stacks, every profile | the only change is `create_host_path` true → false on exactly the converted mounts (37/4/4/4). **First run of the staging stack compared two empty configs** (the harness touched `.env.staging.step3`, not `.env.staging`): redone against `HEAD` in a worktree |
| C3-2 | B0 parser vs `jq`; every bind with `create_host_path: false`; `bind_guard` on the four default stacks | equal counts (37, 4, 4, 4), all false, PASS ×4 |
| C3-3 | 💥 `phpunit.dist.xml` deleted / prod without `secrets/jwt` / a missing source with spaces, then created / control: root-owned directory with a file | exactly that one / reported / reported, then PASS / not reported |
| C3-4 | 💥 the real override: `gateway/app.d` moved away, `up -d gateway` | `bind source path does not exist`, nothing created on the host, no container running |
| C3-5 | custom birth: the override it writes | resolves; database, rabbitmq, realtime, frontend, gateway the same lines as Oliva's; backend-image services without bind mounts or `user:`, on `dev`; the explanations present; `bind_guard` passes on the four custom stacks (prod/staging thanks to PF2's empty `secrets/jwt/`) |
| C3-6 | 💥 a custom app given Oliva's PHP override back; then the directories Docker would make | every missing source reported (17 = an independent `jq` oracle's 17); every Docker-made directory reported as such, nested `config/` included (17 = 17) |
| C3-7 | S10 in `tests/sync-slot-rule.sh`: Oliva changes the override | notice in a custom app, none in a default one |
| C3-8 | `./oliva verify` on Oliva | every step PASS, `mounts` new; the dev stack comes up with the long syntax |
| C3-9 | prod stack really up with the long syntax (`up -d --build --wait`) | rc 0 in 26 s, `/health` answers |
| C3-10 | a custom app born with `--backend=custom`, `app` filled with a Python server, its generated override, `up -d --build --wait` | rc 0 in 14 s, `migrate` exit 0, `/health` through the gateway; **0 root-owned files in `backend/`** (QC8 measured 14 with Oliva's override) |

**The tests themselves had four defects, all found and fixed in this step:** (1) comparing resolved
configs compared each app's generated secrets (now the override's lines); (2) a fixed "15" taken from
QC8, where that app had `backend/src` (now an independent oracle); (3) an extracted block kept a
trailing blank line; (4) **`cmd | grep -q` under `pipefail`**: `grep -q` closes the pipe at the first
match, the writer gets SIGPIPE, the pipeline fails, and under `!` that is a **false PASS**. Every
such assertion in the three phase-C tests now reads the whole output first; the product had one
(`release.sh`'s label lint), fixed. Also: a broken test edit (`true || echo … && exit 1` exits 1).

**Step 4 — the image gate (2026-11-27).** `scripts/lib/image-gate.sh`, an executable (its traps
must not replace the deploys'), two modes: compose (what `verify` and the deploys call: every image
built from the backend's Dockerfile, each service's resolved `command`/`entrypoint`, the backend's
environment as Compose resolves it, the stack's gateway image as probe) and direct (`--image`, for
tests). Wired into `deploy.sh` and `deploy-staging.sh` after `build`, before `down`, and into
`verify` (step `gate`, every profile, after `prod-build`); `backend_health_guard` removed. Test:
`tests/image-gate.sh` (project path, fixtures in `tests/image-gate/`): **21 cases, all as expected,
139 s**.

| # | Case | Result |
|---|---|---|
| C4-1 | G1–G12 of QC5 on the final code, plus G16 (`oliva-probe` in prod), G17 (prod serving `/_oliva/slow`) | as expected. **First run, one wrong expectation of the test:** G4 (`/health` needing the database) does not answer 500, it hangs resolving `database` past the probe's 3 s; the gate fails with "never answered … does /health wait for the database?", which names the real cause. The expectation now accepts either message |
| C4-2 | G18 direct / G20 compose: a stack `command` that does not serve `/health` while the image's `CMD` would | fails: the resolved command is what gets started |
| C4-3 | G19: SIGINT and SIGTERM mid-gate | stopped, "image gate interrupted", 0 containers and 0 networks left. **First run measured nothing:** a `cmd &` job of a non-interactive shell starts with SIGINT ignored, so the signal never arrived; now `timeout -s INT\|TERM` (a foreground process, like Ctrl-C) |
| C4-4 | G13 / G13b: the default prod image through compose, no profile / every profile | PASS, 3 s; every profile checks `oliva-migrate`, `oliva-consume`, `oliva-relay`, `supercronic` |
| C4-5 | G15: the default prod image with no environment | fails: "the server exited while starting", its refusal of empty secrets shown |
| C4-6 | `./oliva verify` on Oliva | the same 16 steps as the baseline, every one PASS, plus `gate` PASS (2 s); no new SKIP |
| C4-7 | real `deploy.sh` in the shared-infra simulation (default, `realtime` profile) | deploy OK, 29 s; gate 3 s before `down` (`oliva-migrate`, `oliva-relay`) |
| C4-8 | 💥 the same, `/health` route renamed in the code (the build still succeeds) | **gate FAIL "answered 404: no /health route", deploy aborted before `down`; the old stack still answers `/health` through the gateway, the same backend container (same `StartedAt`); nothing of the gate left** |
| C4-9 | real `deploy-staging.sh` in the simulation | OK, 29 s; gate 1 s (`oliva-seed` present), then the staging seed ran |

**Step 10 — the proof, end to end (2026-11-27, first part: E1–E8).** On the step-9 code, by the real
paths, every app a throwaway copy. Six defects found, five fixed in this step (the sixth is a friction
entry); every fix proven with its positive case and its 💥.

| # | Case | Result |
|---|---|---|
| E1–E4 | `tests/custom-backend/ci.sh` (birth `--backend=custom`, the control backend, `conformance`, `verify`), then `doctor` on the app | CONFORMANT; `verify` PASS with the six SKIPs named; gate 3 s; `doctor` names the slot, the verdict, SKIPs the PHP checks |
| E5-1 | real `deploy.sh`, custom prod, shared-infra simulation | OK; gate 4 s before `down`; `/health` through the gateway. **Defect 1:** the post-deploy guard `worker-image` (FrankenPHP's) warned on every custom deploy. Fixed: `worker-image` and `worker-env` say nothing under custom (control: the same image with the marker removed still warns) |
| E5-2 | real `deploy-staging.sh`, custom staging, `DATABASE_URL` copied from `.env.staging.example` | **Defect 2:** `migrate` failed, `invalid URI query parameter: "serverVersion"` (libpq): the example still carried Doctrine's parameters, and `~/infra`'s `provision-postgres.sh` prints that form. In prod the same failure comes **after `down`**. **Defect 3:** `deploy-staging.sh` never ran `env check`. Fixed: the example is a plain URL; under custom, `env check` errors on `?serverVersion=`/`charset=` in `DATABASE_URL`; `deploy-staging.sh` runs `env check` before `down`. 💥 prod `.env` with the parameter: aborted before `down`, the old stack serving; 💥 `.env.staging` with it: aborted; a default app with the parameter: still rc 0 |
| E5-3 | custom staging, plain URL | OK; gate 3 s; `oliva-seed` ran; `/health` through the gateway |
| E5-4 | 💥 custom prod with `/health` renamed | gate FAIL in 6 s naming the route, deploy aborted before `down`, the old stack answers |
| E5-5 | default app born from this checkout: real `deploy.sh` (`realtime,realtime-relay`) and `deploy-staging.sh` | both OK; gate 3 s and 2 s; staging seeded; no FrankenPHP guard noise |
| E6 | upstream `release` cut at 1.13.0, a custom app born there, then a synthetic 1.13.1: `backend/Dockerfile` changed, a backend file added, `dev-cache-heal.php` moved to `scripts/oliva/`, a gateway line | `sync.sh start`: the two conflicts (content, rename/delete) settled by the rule; `backend/` byte-identical; the ignored `backend/dev.local` survived; the moved file taken from Oliva; the gateway change in; `sync.sh verify` PASS, `conformance` WARN (no verdict for the new image, as designed) |
| E7 | a default app unchanged | by `tests/verify-slot.sh` V1/V12 and `tests/sync-slot-rule.sh` S4 (in the battery) and E5-5 |
| E8-viri | copy of the third app, 1.10.0 → 1.13.0 | conflicts: `composer.lock` (`sync.sh locks`) and the override where the app mounts `./plan/fixtures`, as PF4 predicted; resolved by the `[merge]` note (Oliva's blocks + the mount in long syntax). After `env init` (the 1.11.0 action, the pair moved from `backend/config/jwt`): `verify` all PASS, gate 3 s |
| E8-fong | copy of finanzas-ong, 1.5.1 → 1.13.0, through the 1.7.0 crossing as documented (tooling first, `sync start`, `init --adopt`) | conflicts in `.env.example` and the override (the app's mailpit, `MAILER_DSN`, a scheduler healthcheck), all the app's own lines. **Defect 4:** `env init` rotated the public `POSTGRES_PASSWORD` and left `DATABASE_URL` on the old one (`env check` red): every `.env` written before 1.12.0 has the URL with `?serverVersion=15&charset=utf8`, which `env init` took for a URL pointed elsewhere. Fixed: the derived form plus a `?…` tail counts as derived. 💥 an external URL with parameters, and the derived form with another password: both left alone. Then the realtime guard asked for `realtime,realtime-relay` (the app publishes): `verify` all PASS, gate 2 s |
| E8-crypto | copy of crypto-pulse, 1.5.1 → 1.13.0, same crossing, `queues,cron,realtime,realtime-relay` | conflicts in `.env.backend` (the pre-1.6.0 credentials and `MERCURE_URL=http://backend/…`), `.env.example`, `doctrine.yaml` (its `vector` mapping), `messenger.yaml` (its routes): Oliva's side plus the app's. Defect 4 again, fixed by the same change. `verify`: every step PASS but `schema`, the app's own known pgvector/HNSW drift (it runs with `OLIVA_VERIFY_SKIP=schema`); gate 3 s |
| E8-all | **Defect 5:** PHPUnit warned on every run in all three apps (`.phpunit.result.cache`: permission denied). Dev runs as the host's user, `/app` is root's, so `cacheDirectory` could not be created and PHPUnit fell back to `/app`. Since 1.8.0, unseen | fixed in `oliva-test`: the cache goes to `var/cache/phpunit` (the user's bind mount) when `/app` is not writable; measured in the crypto copy: no warning, 18/18, the file on the host; the old script still warns |
| E8-name | **Defect 6** (friction X25): a copy named like the app (`git clone ~/viri-engine <scratch>/viri-engine`) has the same project name: its build **overwrote the real app's `viri-engine-backend:dev/prod` and `-frontend:prod` tags**, and its `up` attached the real `viri-engine_db_data` volume. Nothing was written: `up` failed at create (no container started), the three tags were removed so the real app rebuilds from its own source on its next `up`; the copies were renamed `e8*`. `project-guard` only sees running containers | not fixed in this step |
| battery | every suite again on the final code (`dc76adc`) | sync-slot-rule 45, init-custom 38, bind-mounts 34, custom-guards 37, image-gate 23, verify-slot 72, probes P1–P9, `ci.sh`, negatives 10/10, `./oliva verify` on Oliva: all PASS |
| Q5 | the phase-3 probe of E-unbundle-roles re-run: an app born `--backend=custom` with the control backend, the frontend replaced by an nginx of the app's own | `/` from nginx, `/health` from the Python backend, `env check` shows `backend custom` and `frontend REPLACED`, `verify` PASS (named SKIPs), no Oliva file edited. X16 closed. **Finding X26 (open, since 1.9.0):** the `GATEWAY_*_UPSTREAM` knobs `.env.example` documents never reach the gateway; they work only in a compose file of the app's own, which is what the probe used |
| X26 (step 10b) | the gateway's upstream knobs, fixed before the cut (decisions and tests: runbook C, step 10b) | the knobs reach the gateway in every stack and staging reads its own; `env check` stops a deploy on an upstream that goes nowhere; an external Mercure hub works end to end through the app's gateway. Three more found on the way: `env check` read `https://host` as a host named `https` (fixed), the realtime guards told the reader to point the knob at an external hub and then aborted anyway (fixed), and an upstream receives the client's `Host` (measured, documented: X28). X27 (no app service inside the production stack) recorded. Static suite 53/53, live suite 21/21, 12 blow-ups red |

## Phase B results

**Step 1 — slot-neutral targets (2026-11-20).** `frankenphp_dev`/`frankenphp_prod`/`frankenphp_staging`
→ `dev`/`prod`/`staging` in the Dockerfile, the compose files, the scripts and the live docs
(old `UPGRADING.md` sections, `agent-commits.md` and closed epics keep the old names as
history). `frankenphp_upstream`/`frankenphp_base` kept (internal, parsed by the scripts).
A leftover old name fails loudly: `target stage "frankenphp_dev" could not be found` (rc 17).
Prod and staging build; the rename invalidated no cache (the prod image came out identical:
RB6 closed). `verify` all green.

**Step 2 — `oliva-seed` (2026-11-20).** `backend/frankenphp/seed.sh`, copied in the `dev`
and `staging` stages only. Group = `OLIVA_SEED_GROUP`, else the environment. Measured: present
in `dev` and `staging`, **absent from `prod`** (`docker run --entrypoint oliva-seed` → 127),
next to the fixtures bundle already missing there (P4); dev seed purges and loads the `dev`
group; `OLIVA_SEED_GROUP=staging` switches it; an unknown group fails (rc 1, "Could not find
any fixture services"), as the contract's "fail on an incompatible target" asks.
`deploy-staging.sh` calls `oliva-seed` (measured end to end at the gates, step 9).

**Step 3 — the public-secrets list leaves `backend/frankenphp/` (2026-11-20).** Now
`scripts/oliva/known-public-secrets.sha256`, reaching the backend and hub builds through a
named build context `oliva` (one YAML anchor shared by the five services built from the
backend image; `verify`'s `ci-build` passes `--build-context`). Measured: every backend-image
service and the hub carry the context in dev and prod (`config`); **bake with the
`docker-container` driver, as CI, builds both images (RB1 closed)** and the list inside is
byte-identical to the repository's; `env check` reads the new path (a historical
`APP_SECRET` from git → "publicly known value", rc 1); `verify` all green.

**Step 4 — five default fixes (2026-11-20).**

| # | Fix | Measured |
|---|---|---|
| S44 | `SYMFONY_TRUSTED_HOSTS` declared (empty in `.env.example`), warned on a production stack while empty | empty behaves exactly as unset (any Host accepted, measured), so declaring it is safe; the warning appears on `--prod` only and disappears once set |
| S45 | **Found while testing S44:** a value that does not accept `localhost` breaks the backend's own healthcheck (`curl http://localhost/health` → 400), so `up --wait` fails after `down` | `'^example\.org$'`: `up --wait` rc 1, health stuck in `starting`. `'^(localhost\|example\.org)$'`: healthy, the domain 200, a foreign Host 400. Now an `env check` **error** (deploys stop before `down`): bash ERE per comma-separated pattern, case-insensitive; Symfony splits on commas too (measured), and a pattern bash cannot parse (PCRE `(?:…)`, which Symfony accepts) is a warning, not a guess. The `.env.example` example keeps `localhost` |
| S46 | Plain `DATABASE_URL` (manifest, `.env.example`, `backend/.env`); `charset: utf8` in `doctrine.yaml` | **libpq refuses the old form**: `psql` → `invalid URI query parameter: "serverVersion"`, so a non-PHP backend could not use the URL Oliva wrote. A fresh `env init` writes the plain URL; an old `.env` with the parameters still passes `env check`, and `env init` leaves it alone. With the cluster's default `client_encoding` switched to `SQL_ASCII`, Doctrine still talks UTF8 (the configured charset); the control without it was inconclusive (the cache-freshness race of X19 may have kept the old config), so the configured charset is the belt, not a measured necessity |
| S47 | `oliva-migrate` fails fast and says why | wrong password, unknown database, unknown role: exit 1 in 0–1 s (was 67 s), last line `oliva-migrate: cannot reach the database: SQLSTATE[08006] … FATAL: …` (a wide `COLUMNS` keeps Symfony from wrapping it); an unresolvable host is still retried (74 s: the database may be starting); healthy: exit 0. `db_reason` survives `pipefail` with no match (the X17 class) |
| S48 | The gateway's own 502/503/504 on `/api*` and `/health` as JSON, security headers in a shared snippet | backend stopped: `502 application/json {"error":"backend unavailable","status":502}` with `nosniff`; `/` unchanged; **an upstream's own 502 passes untouched** (`text/plain`, its body: RB3 closed) |
| S49 | Gateway trust by topology (QB4): `prod.yml` `127.0.0.1/32`, shared infra `private_ranges`, dev unchanged; `env check` warns on a widened standalone production gateway | resolved values per stack as intended; the warning only on a widened standalone production stack; **a forged `X-Forwarded-For` from a private peer is dropped in standalone production** (`xff=[172.19.0.1]`; P8 forwarded it). Shared infra keeping the edge's address: measured at the gates |

`verify` all green after the step.

**Step 5 — the contract document (2026-11-20).** `docs/oliva/backend-contract.md`, product,
linked from the guide and the README template. Written from the default as measured (P1–P10,
S1–S49); the suite ids K1–K10 are cited, their checks are step 6.

| # | Measurement | Result |
|---|---|---|
| S50 | The default backend's own error on `/api`, `prod` image | `GET /api/nope` → `404 text/html` (Symfony's error page), also with `Accept: application/json`: no serializer is installed, so errors render as HTML. The error envelope became a **recommended** clause the default does not meet; fixing the default is friction X20 (the maintainer's call: not in this phase) |

**Step 6 — the conformance suite (2026-11-20).** `scripts/oliva/conformance.sh` and its
throwaway harness `scripts/oliva/conformance.compose.yml` (project `<app>-conformance`, no host
port, a probe container makes every request, always removed). K1–K10 as in the runbook, with
three sharpenings measured into them: K1 also requires `Content-Type: application/json` and a
body Postgres parses as JSON (no `jq` on the host); K3/K4 compare a **fingerprint** of the
database (schema from `pg_dump` plus an exact row count per table), so "idempotent" and
"nothing half-applied" are observed, not inferred from exit codes; K6 seeds staging twice and
requires the same data (replaces, does not add). K10 reads the gateway's trust from what
`docker-compose.prod.yml` and `docker-compose.shared-infra.yml` ship (resolved by Compose in a
scratch directory with the host's `.env` ignored), and tests both topologies.

| # | Measurement | Result |
|---|---|---|
| S51 | The default (this checkout's `prod` and `staging`) | CONFORMANT, 73–85 s; K5: unreachable database exit 1 in 64–67 s, wrong password in 1 s; K7 exit 0 in 0.1–0.2 s; K4 `exit 7 and 0` (the extension race of S8) |
| S52 | **Positive control: a conforming backend in Python** (scratch image: `http.server`, `psql`, a SIGTERM handler) | CONFORMANT, 37 s. The suite holds for a non-PHP backend |
| S53 | **Negative controls, each with one thing broken** (scratch images, not committed) | every one fails its assertion: `/health` as HTML, 404, non-JSON → K1; `/health` querying the database → K2, **also with the default's own PHP** (500 `text/html`); a migrate that is not idempotent or that appends → K3; one that races (check, sleep, insert) → K4 only; one that exits 0 on error or never gives up → K5 (the latter by timeout, 141 s); `oliva-seed` in `prod`, missing in `staging`, or appending → K6; a PID 1 ignoring SIGTERM → K7 (137); a silent server → K9 (WARN, exit 0); a migrate needing a URL parameter → K3 FAIL and K8 WARN, and with `--db-url-suffix` K8 WARN only; standalone trust widened to `private_ranges` → K10, shared-infra trust narrowed to `127.0.0.1/32` → K10 (the edge's address lost); no `--staging` → K6 SKIP, exit 2. Final regression with the final script: 22/22 as expected, no leftover |
| S54 | Interrupts: SIGINT and SIGTERM to the process group at 2, 12 and 20 s | exit 130 / 143, `INTERRUPTED`/`TERMINATED: no verdict`, nothing left (containers, networks, volumes, temp directory) |
| S55 | A second run while one is in progress; `--keep` then `--down` | the second is refused and the first ends CONFORMANT; `--down` removes everything, twice in a row |
| S56 | A builder of the `docker-container` driver (CI's) | CONFORMANT, 93 s from untagged images |

Found by the controls and fixed in the step (each would have been silent): **a `diff` under
`pipefail` killed the run** right after printing a K3/K4/K6 difference, so the remaining
assertions and the verdict never appeared; **Ctrl-C did not stop a run** (`docker compose`
catches SIGINT and exits normally, bash went on, and the run ended CONFORMANT after an
interrupted step), then the trap's message went to a redirected file the cleanup deleted;
**`docker logs --since` without a zone is local time**, so K9 failed on this UTC−3 host while
CI (UTC) would have passed, and on a UTC+ host it would have passed a backend that never logs a
request; **a missing image read as "oliva-seed exists in production"** (`docker run` exit 125);
**the removal command `--keep` printed did nothing** (it needs variables only the script
sets); **with a `docker-container` builder the built images never reached Docker**; Compose
2.26's `up --wait` rejects a service with `healthcheck: disable`. K4 is SKIP, not FAIL, when K3
fails: its failures would only repeat K3's.

**Step 7 — CI and the verb (2026-11-20).** `./oliva conformance [<image> [--staging
<image>]]`, `--down`, `--keep`, `--db-url-suffix`. CI job `conformance`: two `bake-action`
builds (prod, staging; GHA cache in scopes of their own, since a plain `docker buildx bake`
step has no access to the cache token) and the suite on `oliva-ci-backend:prod`/`:staging`.
The bakes were run locally as CI runs them (`docker-container` driver): both images build;
the job itself runs on the first push.

**Step 8 — docs and upgrade notes (2026-11-20).** `UPGRADING.md` 1.12.0 (header "unreleased"
until step 10), three labelled actions, the linter of `release.sh` green: `[merge, guard:
backend]` the targets and the `oliva` context, `[decision, guard: env]` trusted hosts, `[host]`
a proxy in front of a standalone stack (not detectable: acknowledged). The guide gains "The
backend's image and its contract"; concepts (trusted proxies now by topology, the seed),
qa-y-staging and the README follow.

| # | Measurement | Result |
|---|---|---|
| S57 | A build without the `oliva` context; a build of `frankenphp_dev` | `pull access denied, repository does not exist` (BuildKit takes `--from=oliva` for an image: misleading); `target stage "frankenphp_dev" could not be found`. Both after `down` in a deploy |
| S58 | New `build_guard` (every service with a `build:`: target is a stage of its Dockerfile; `--from=oliva` needs the context), wired into verify step `backend` and both deploys before `down` | flags an override with `frankenphp_dev` (names the new target) and an app service building `backend/Dockerfile` without the context (prints the fix); passes the dev, prod and four-overlay staging stacks and an app service with the context. First version had a false positive: tab-separated fields collapsed an empty target under `read`, fixed with `\x1f` |
| S59 | `verify` on this checkout after steps 6–8 | all green, 44 s |

Found while documenting, fixed: `.env.example` still named `backend:80` as the realtime
upstream (stale since 1.10.0); `concepts.md` showed `docker compose build --target`, a flag
that command does not have; the CI table of `qa-y-staging.md` and the README missed jobs.
Out of scope, recorded: friction X21 (`deploy.sh` stops the stack before building).

**Step 9 — gates (2026-11-20).** Besides the per-step measurements (S44–S59):

| # | Gate | Result |
|---|---|---|
| GB1 | `verify` on this checkout, final tree | 16 PASS, `ci-build` skipped (no extensions); shellcheck clean on the touched scripts |
| GB2 | The suite on the default; every negative control | S51–S56: CONFORMANT; 22/22 controls as expected |
| GB3 | **Shared-infra simulation** (`proxy_net`, `data_net`, `pgvector:pg15` aliased `postgres`, databases provisioned with non-superuser roles and the extension created as superuser, as `~/infra` does; a scratch app with a probe controller, never committed) | `deploy.sh` rc 0 in 25 s, `migrate` against the external Postgres as a non-superuser; an edge (`caddy`, `tls internal`, on `proxy_net`): Symfony resolves the address **the edge saw** (`172.19.0.1`) with `isSecure()` true, a forged `X-Forwarded-For` from outside is dropped by the edge; frontend off `proxy_net`, backend on `data_net`. `deploy-staging.sh` rc 0 in 28 s, seeded through `oliva-seed` on its own database, production's untouched. The trusted-hosts warning shows on the production deploy, not on staging. **`build_guard` in the real deploys** (an old target and an app service without the `oliva` context injected): both abort before `down`, the running stacks untouched and serving. **Found:** in the deploys the guard printed only `warn: command not found` (the deploys do not source `lib.sh`); fixed in `aa124e7`, then both print the service and the fix |
| GB4 | **The declared clauses, re-measured on 1.12.0** (scratch probe) | Draining (P10), production worker mode behind the edge, ×2: the 3 s request completes (200), the stop waits 2.84–2.89 s, exit 0. Client address (P9), standalone production: host → gateway with a forged header → the peer (`172.23.0.1`; was `6.6.6.6`); a container on the app network → gateway, forged → its own address (was `6.6.6.6`); a container on the app network → backend directly, forged → `6.6.6.6` (the backend trusts the private ranges: the limit the contract states) |
| GB5 | **Sync rehearsal**: a copy of the third app (on **1.10.0**, a double jump) against a scratch 1.12.0 cut made by the real `release.sh` (composer audit clean, `release` without Oliva's project files) | the app's own 1.10.0 `check` dies with 141 (X17, fixed since 1.11.0's script; the row already says to go to `start`); `start`: **clean merge**, the shared override taken with the new targets; `doctor`: the JWT error with its fix, and as pending only the unguarded `[host]` item; `env init`: JWT pair generated, the old `DATABASE_URL` with parameters left alone, `env check` ok; `locks`: no change; `verify`: all green, `ci-build` included (the app has `bcmath`), 2 min; `./oliva conformance` on the app's backend: CONFORMANT, 85 s (its fixtures carry the `staging` group) |
| GB6 | Manual steps the sync needed | one: `./oliva env init`, 1.11.0's `[local, guard: env]` action. Nothing unlabelled |
| — | Not run | CI (the branch is not pushed: the `conformance` job runs for the first time there, its GHA cache cold); a real host (there is none: the standalone NAT-vs-proxy question of B-F3 stays open); the long jump of the first app (1.5.1) |

## Phase B baseline (step 0, 2026-11-20, on 1.11.0)

Scratch clone of `main` at `330c3f6`, production stack, a scratch controller (`/api/gt/ip`,
`/api/gt/slow`) for 0.7 only, never committed. What the suite must later reproduce.

| # | Question | Answer |
|---|---|---|
| P1 | `/health` with the database stopped | 200 `application/json` `{"status":"ok"}`, direct and through the gateway; the backend stays `healthy` 35 s later. Liveness has no I/O |
| P2 | `oliva-migrate`, database unreachable | exit 1 after 68 s |
| P3 | `oliva-migrate`, **wrong password** | exit 1 after 67 s too: an authentication failure is retried 60 times although waiting cannot fix it (the exit-255 shortcut does not catch it), and the last line printed is `dbal:run-sql`'s usage text, not the error (finding B-F1) |
| P4 | Seeding in prod | `doctrine:fixtures:load` not defined (rc 1); `oliva-seed` does not exist yet |
| P5 | A plain `DATABASE_URL` (`postgresql://u:p@database:5432/app`) | `oliva-migrate` exit 0, the same as with `?serverVersion=15&charset=utf8`; the parsed parameters carry no `serverVersion` and nothing breaks (`doctrine.yaml` sets it) |
| P6 | Client encoding without `charset` | UTF8 on a UTF8 database **and on a `SQL_ASCII` one** (where `psql` reports `SQL_ASCII`): without `charset` the driver gets the cluster's default `client_encoding` (UTF8, `source=default`). On an external Postgres whose cluster default was changed, it would follow that (finding B-F2) |
| P7 | Gateway with the backend stopped | `/api/x` and `/health`: **502, empty body, no `Content-Type`**; `/` still served |
| P8 | Gateway `X-Forwarded-For`, echo upstream, host at `172.19.0.1` | default `private_ranges`: a forged `6.6.6.6` is forwarded as `6.6.6.6, 172.19.0.1` (the host is a private peer, so trusted); `GATEWAY_TRUSTED_PROXIES` narrowed to a range without the host: forwarded as `172.19.0.1`, the forgery dropped |
| P9 | Client IP Symfony resolves | through the gateway, forged: `6.6.6.6`; straight to the backend from any container on the app network, forged: `6.6.6.6`; with `SYMFONY_TRUSTED_PROXIES=127.0.0.1`: the peer (`172.19.0.2`). The trust does what it is configured to do; the breadth of the configuration is the question (B-F3) |
| P10 | SIGTERM during a 3 s request, worker mode, ×2 | the response completes (200, `slept` 3.0), the stop waits the remainder (2.4–2.5 s), exit 0. The declared draining clause holds for the default |

**B-F3, the one that matters.** Both hops trust every private peer by default (gateway
`private_ranges`, backend `PRIVATE_SUBNETS`). Right behind the shared-infra edge proxy. But:
(a) in a **standalone** production stack the gateway is the edge, and whether it sees the
client's real address or a Docker bridge address (private, so trusted) depends on how Docker
publishes the port on that host (NAT keeps the client address; a userland proxy does not).
If it sees a bridge address, anyone can forge their IP and login throttling is void. Not
measurable without a real host; to verify on one. (b) In shared infra, any container of any
app on `data_net` can reach this backend directly with a forged header (noted in phase A as
a threat-model line; P9 confirms the mechanism). Decision needed before step 4 (see the
runbook's step 0 outcome).

## Phase A baseline (step 0, 2026-11-20, on 1.10.0)

Scratch clone of `8239ab0`, project `m1`, this machine. The numbers phase A is compared to.

| # | Measurement | Result |
|---|---|---|
| B1 | Prod stack, a migration that fails (`SELECT 1/0`), no profiles, `up -d --build` as `deploy.sh` runs it | **rc 0.** Backend `Restarting`, 8 restarts in 25 s, the error only in its log. Gateway `healthy`. `GET /health` through the gateway: `502` with **no content type** (input to B9) |
| B2 | Same, `COMPOSE_PROFILES=realtime` | rc 1, `dependency failed to start: container m1-backend-1 is unhealthy` |
| B3 | `docker compose stop`, dev | worker 10.3 s exit 137; realtime-relay 10.3 s exit 137; backend 0.2 s; gateway 0.3 s; realtime 0.2 s (all exit 0) |
| B4 | Same, prod (worker mode) | worker 10.2 s exit 137; realtime-relay 10.3 s exit 137; backend 0.2 s exit 0 |
| B5 | Dev reload, classic mode, three runs | a controller edit visible after 1.6 / 0.9 / 2.9 s (opcache's default `revalidate_freq` of 2 s); a `services.yaml` parameter after 0.36 / 0.37 / 0.39 s |
| B6 | Cold `up -d --wait`, images built | dev 17.4 s (no profiles), 23.3 s (`queues,realtime`); prod 16.8 s, 22.8 s |

Consequence for the runbook: step 7's reload criterion is "no worse than B5", not an
absolute 2 s, since classic mode already reaches 2.9 s.

## Phase A results

**Step 1 — `pcntl` (2026-11-20).** R1 closed: `pcntl` loads in FrankenPHP's own SAPI
(`extension_loaded` true from a request, dev classic and prod worker mode), no new log
lines, 50/50 and 100/100 `/health` at 200, `verify` all green on this checkout.

| # | Measurement | Before (B3/B4) | After |
|---|---|---|---|
| S1 | Worker stopped during a handler doing a 4 s Postgres query + 3 s CPU, dev ×2 and prod | 10.2–10.3 s, exit 137 | 5.4 / 5.9 s (dev), 5.7 s (prod), exit 0; the handler ran to its end; queue 0 ready, 0 unacked |
| S2 | Handler longer than the grace period (14 s query) | — | SIGKILL at 10.2 s, the message back in the queue, handled on restart: **at least once, never lost** |
| S3 | Relay idle stop, ×3 dev, ×1 prod | 10.3 s, exit 137 | 0.2–0.3 s, exit 0: the LISTEN wait does not hold the signal |
| S4 | Backend stop, prod | 0.2 s | 0.3 s |
| S5 | A signal during `sleep()` in a handler | — | `sleep(5)` returned after ~1 s: signals cut sleeps short. Written in the guide |
| S6 | Relay SIGKILLed mid-POST to a paused hub | — | the row stays delivered until `redeliver_timeout` (3600 s): a duplicate or a one-hour delay. Friction X18; graceful stops no longer cause it |

Grace period: none of Oliva's services needs more than 10 s, so no fixed
`stop_grace_period`. The worker gets `WORKER_STOP_GRACE_PERIOD` (default `10s`, project
`.env`): S2 shows an app with long handlers needs a knob, and without one its only way out
would be editing an Oliva file.

**Step 2 — `oliva-migrate` and concurrency (2026-11-20).** R2 closed: **no lock.**

| # | Measurement | Result |
|---|---|---|
| S7 | No database reachable | waits, gives up after 70 s (60 attempts), exit 1, the driver error on stderr |
| S8 | Two runs 0.5 s apart, fresh database, a migration of `pg_sleep(5)` + `CREATE TABLE` | one exit 0 (both migrations applied); the other exit 7, `Unique violation … (extname)=(vector)` (two concurrent `CREATE EXTENSION IF NOT EXISTS` race, a known Postgres behaviour). Each version recorded once, the table created once |
| S9 | Same with the extension already there (the usual case) | one exit 0; the other exit 7, `relation "race_probe2" already exists`, rolled back by `--all-or-nothing`. Each version once, the table once |
| S10 | A third run after the race | exit 0, `Already at the latest version` |

So the clause holds as "one wins, the other fails non-zero, nothing half-applied": Postgres
DDL is transactional and `--all-or-nothing` keeps the whole run in one transaction. The
loser's message points at the migration instead of at the race. A lock would turn it into
"wait, then nothing to do", at the cost of a PHP wrapper holding a session lock; not worth
it while a stack runs exactly one `migrate`. Does **not** hold for a migration that opts out
of transactions (`isTransactional(): false`, `CREATE INDEX CONCURRENTLY`): the app's choice,
one line in the guide.

**Steps 3–4 — the entrypoint lets go, the `migrate` service (2026-11-20).** One commit:
taking the migrations out of the entrypoint without the service would leave the repository
broken in between. JWT key generation stays in the entrypoint until step 6, for the same
reason. Nothing in `scripts/`, `docs/oliva/` or CI relied on `compose run backend …`
migrating as a side effect (grep).

| # | Measurement | Result |
|---|---|---|
| S11 | `config --format json`, five stacks (dev; prod; prod+shared-infra; prod+shared-infra+staging; prod+staging), `--profile '*'` | `migrate` with the right image and target in each, `healthcheck: disable`, `data_net` in shared infra and no `database` dependency there; backend, scheduler, worker and relay depend on `migrate: completed_successfully` in all five; worker and relay keep `backend: healthy`. R3 (the `!override` trap) closed |
| S12 | Staging with a marker `DATABASE_URL` in `.env.staging` | `migrate` resolves `APP_ENV=staging` and the staging database, like every other service |
| S13 | **M1 again, prod, no profiles, plain `up -d --build` (what `deploy.sh` runs today, no `--wait`)** | **rc 1**, `service "migrate" didn't complete successfully: exit 7`; the backend stays `Created`, never started on a broken schema. Before: rc 0 and a restart loop (B1). Migration fixed: rc 0, everything healthy |
| S14 | Dev: a new migration added to a running stack, then `docker compose up -d --wait` | applied (rc 0, table created) |
| S15 | Dev: a broken migration added to a running stack | rc 1 with the migrate message; the running backend stays up and healthy |
| S16 | Two plain `up -d --wait` in a row | only `migrate` runs again; backend, worker and relay are not restarted |
| S17 | `verify` on this checkout | all green; `migrate Exited (0)` |

**Step 5 — a real healthcheck, loud deploys (2026-11-20).** Measured with the real
`deploy.sh`/`deploy-staging.sh` on a local shared-infra simulation (`proxy_net`, `data_net`,
a `pgvector:pg15` container aliased `postgres`, a scratch app pointing `DATABASE_URL` at it).

| # | Measurement | Result |
|---|---|---|
| S18 | `deploy.sh`, healthy path | rc 0; `migrate` waited for the external Postgres and exited 0; backend healthy through its own `/health` (healthcheck `curl … /health`) |
| S19 | `deploy.sh`, a broken migration | rc 1, `service "migrate" didn't complete successfully: exit 7`, and the migration's SQL error printed by the script |
| S20 | `deploy.sh`, `/health` answering 500 (the backend starts but is not healthy) | rc 1 after 132 s, `container … is unhealthy`, the backend's access log printed. Before phase A, with no dependent profile, this deployed as OK |
| S21 | `deploy.sh` with no `/health` route | aborted **before `down`** by `backend_health_guard`; the running backend untouched (same start time) and healthy |
| S22 | `deploy-staging.sh`, healthy path | rc 0; `migrate` migrated the **staging** database; `fixtures:load --group=staging` purged and loaded; the production database untouched |
| S23 | `doctor`, failed and passed `migrate` | failed: exit code, the SQL error, the fix (`docker compose up -d --wait`); passed: `last run: exit 0 (<time>)` |
| S24 | The guard against this repository and the three apps (read only) | passes on all four; fails on a copy without `HealthController` |

R6 closed: every long-running service has a healthcheck except the frontend, which `--wait`
treats as ready once running, as `verify` already did. Not a regression; noted.

**Step 6 — JWT keys under provisioning (2026-11-20).** The pair lives in `./secrets/jwt` in
every environment, created by `./oliva env init`, mounted read-only into backend, worker,
scheduler and relay; the entrypoint no longer generates it.

| # | Measurement | Result |
|---|---|---|
| S25 | Fresh `env init` | pair generated, `private.pem` 0600 and `public.pem` 0644, owned by the host user; `env check` ok |
| S26 | Pair missing | `env check` error: "every login would fail → ./oliva env init" |
| S27 | Pre-1.11.0 dev pair only in `backend/config/jwt` | `env check` error naming the move; `env init` moved it, byte-identical private key, `env check` ok |
| S28 | Empty `secrets/jwt` owned by root | `env init` gave it back to the host user (through a root container) and generated the pair |
| S29 | Dev, `lexik:jwt:check-config` in backend, worker, relay | "correct" in all three; the nested `./secrets/jwt` mount wins over `./backend/config` (R5 closed) |
| S30 | Prod (root in the container), same command | "correct" in all three; the mount is read-only (`touch` refused); `secrets/jwt` still owned by the host user after the run (the root-owned gotcha is gone) |
| S31 | **Found on this checkout:** `secrets/jwt` root-owned 0600 from an older local prod run, plus a different pair in `backend/config/jwt` | the dev backend (uid 1000) could not read the key (`does not exist or is not readable`) while `env check` passed, since its passphrase check reaches root-owned keys through a root container. A silent failure: fixed in this step. `env check` now errors when the key is unreadable by the user the backend runs as (dev) and warns otherwise; `env init` gives such a directory back; a leftover pair in the old location is a warning ("no longer read, delete it"). After `env init`: `The configuration seems correct.` |
| S32 | `verify` on this checkout | all green |

**Step 7 — dev in worker mode (2026-11-20).** `worker.dev.Caddyfile` (the prod worker block
plus `watch` on `src/**/*.php`, `config/**/*.{yaml,yml,php}`, `.env`, `public/index.php`).
The gate stopped once, as Q4 requires; the maintainer chose option A (worker mode plus a
detector), recorded here.

| # | Measurement | Result |
|---|---|---|
| S33 | Patterns for `templates/` and `translations/` (absent in Oliva and in all three apps) | each floods the log on start (`watcher was closed prematurely` ×5, `giving up watching`). Removed: Twig checks template freshness on render in debug |
| S34 | Code reload (same probe as B5) | 0.01–0.32 s (classic: 0.9–2.9 s) |
| S35 | YAML reload, edits spaced 3 s, rename and in-place writes | 0.2–0.75 s, all six seen |
| S36 | Idle 120 s | 0 watcher restarts: no reload loop |
| S37 | Syntax error in a controller | readable error, recovery 0.06 s after the fix, no restart |
| S38 | Xdebug with a trigger, listener on the host | DBGp `<init … fileuri="file:///app/public/index.php">` received from a worker request |
| S39 | Request isolation smoke | a `ResetInterface` service is reset between requests (Symfony's `services_resetter` runs in dev workers); a `static` property leaks between users (`bob` sees `alice`). That leak class used to appear first in staging |
| S40 | **Code edit then YAML edit, back to back** | the old YAML value served (worker mode 2/8, then 9/30); `services.yaml` and the compiled container carry the **same mtime second**. Symfony's freshness check is in whole seconds, equal counts as fresh; `touch` triggers no watcher event. **Also in classic mode:** a stale container compiled in the same second as a restore was found after the classic run (1 in 17). Worker mode makes it far likelier because it recompiles right after each edit |
| S41 | Detector (`dev_cache_stale_check`: same whole second, later nanoseconds, for every path a `*.meta.json` tracks) against the real outcome | 44 runs: 10 true positives, 0 false positives, 34 true negatives, 0 false negatives; the printed fix worked 10/10 |
| S42 | `verify` `worker-mode` with `FRANKENPHP_CONFIG=` in `.env` | red; green again once removed |
| S43 | `verify` on this checkout (dev now in worker mode) | all green, `phpunit` included; `doctor` shows the cache line |

Healing it on its own (rather than detecting it) is friction X19, with a design to measure.

**Step 9 — gates (2026-11-20).** Besides the per-step measurements above:

| # | Gate | Result |
|---|---|---|
| G1 | `verify` on this checkout, final tree | 16 PASS, `ci-build` skipped (no extensions) |
| G2 | Shared-infra simulation, final tree: `deploy.sh` then `deploy-staging.sh` on a scratch app that had been deployed with the step-5 tree | `env check` caught the root-owned `secrets/jwt` the old entrypoint had left (the `[host]` action, for real); `env init` gave it back; both deploys rc 0; `lexik:jwt:check-config` correct in backend and relay; staging seeded; `secrets/jwt` still host-owned |
| G3 | **Sync rehearsal**, a copy of the third app (1.10.0) against a scratch 1.11.0 `release` cut exactly as `release.sh` does | `check` listed the 1.11.0 notes; `start`: **clean merge**, no conflict (its shared override carries services of its own); `doctor` showed the JWT error and its fix, and no unguarded pending action (correct: both are guarded); `env init` moved the app's own pair, byte-identical; `verify` all green, `ci-build` included (the app has PHP extensions); JWT correct in worker mode |
| G4 | Manual steps the sync needed | one: `./oliva env init`, the labelled `[local, guard: env]` action. Nothing unlabelled |
| — | Not run | the long-jump rehearsal on the first app (1.5.1 → 1.11.0, expected to hit X17 first); no CI run (the branch is not pushed) |

Found during the gates: the 1.11.0 note pointed at this epic, which apps do not carry; now
says so.

## Out of scope

OpenAPI (B7); correlation ids (A8); `kid` rotation (A2); connection budget beyond one line
(A7); a second default backend; Symfony 8.4 itself.
