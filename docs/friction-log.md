# Friction log

Every friction found while using Oliva, in one place. This is the optimization
backlog of roadmap item 1: what to fix is decided from here, ranked by how often
it hurts and how quietly, not by intuition. Method, phases and reasons:
[`roadmap/epics/E-friction-log.md`](roadmap/epics/E-friction-log.md).

**Rules.** A row is never deleted: a fixed one keeps the hash that fixed it.
During a run, record and continue; only a silent failure with security impact is
fixed on the spot. *Measured* means reproduced or read from the repos;
*reported* means taken from an agent's notes. *Silent* means nothing warned.

**Axes.** `T` temporal (time lost, or repeated per app / per sync / per run) ·
`S` spatial (shipped and never used) · `X` security and correctness.

**Status.** `open` · `fixed <hash>` · `accepted` (known, deliberately left).

## Entries

| # | Friction | Evidence | Frequency | Silent | Candidate fix | Status |
|---|---|---|---|---|---|---|
| T1 | CI waits ~9.5 min on the Mercure reachability step | measured, two runs | every CI run, every app | yes (green, just slow) | cut the SSE stream at 5 s | fixed `9ab188d` |
| T2 | `agent-commits.md` conflicts on every sync | measured: both sides append to one file; the only conflict of the last `finanzas-ong` sync | every sync | no | an app is born with an empty log of its own | fixed in 1.7.0: the log is an identity file, never merged; existing apps once they cross over |
| T3 | Shared files rewritten by the app conflict forever | measured: `README.md` 241+/178− and 150+/193− against Oliva; `AGENTS.md` 119+/295− in `crypto-pulse` | every sync that touches them | no | split what Oliva owns from what the app writes | fixed in 1.7.0: identity files are the app's, the guide moved to `docs/oliva/`; existing apps once they cross over |
| T4 | Two apps cannot be up at once in dev | measured: every app publishes 80, 3000, 5432; reported in three agents' notes | whenever a second app is needed | no (port error) | host ports from variables, or none by default | fixed `a451b3d`: dev host ports from `${*_PORT:-default}`, defaults unchanged |
| T5 | A backend file that is not bind-mounted goes stale inside the image | reported, the third app: a fixed `phpunit.dist.xml` kept failing in the container. Mechanism measured in run 1: dev mounts `src`, `tests`, `config`, `migrations`, `public` and the single file `.env`; `phpunit.dist.xml`, `composer.json` and any new `.env.test` are baked | whenever such a file is edited | yes | mount it, or have `doctor` compare | fixed `a451b3d`: split by class — `phpunit.dist.xml` is mounted; the build inputs (composer.*, symfony.lock, php-extensions.txt) are compared by `doctor`, which says rebuild |
| T6 | Upgrade actions done by hand | measured: 1.6.0 has 5, 2 with a guard | every release that has them | partly | more guards; fewer actions | open |
| T7 | Files written by the containers are owned by root on the host | measured, run 1: the generated migration, `backend/config/jwt`, `backend/config/reference.php`, `frontend/node_modules`. The app directory cannot be deleted without a `chown` | every generated file | yes | run dev containers as the host user | fixed `a451b3d`: the dev backend/scheduler/worker run as `${HOST_UID:-1000}:${HOST_GID:-1000}`; var bind-mounted, Caddy storage via XDG to /app/var. Frontend still root (node_modules is an anonymous volume) |
| T8 | The README stops at `doctor` | measured, run 1: nothing says how to add a first entity, migration or test; `docker compose up` is given in the foreground, so the next command needs a second terminal | per app | no | a "first feature" section; `up -d --wait` | fixed in 1.7.0 |
| S1 | The live demo is never removed | measured: `live.php` and `live.js` in all three apps; a dead showcase link in one | per app, forever | yes | the demo is opt-in at birth | fixed in 1.7.0 for new apps (`init` removes it); existing apps by hand |
| S2 | Unused services ship to every app | measured: `rabbitmq` and `worker` blocks in three apps, used by one; Mercure and pgvector unused in one | per app | yes | roadmap item 3 | open |
| S3 | An app is born with Oliva's identity | measured, the third app: `AGENTS.md` byte-identical to Oliva's after two weeks; 21 inherited entries in `agent-commits.md`; Oliva's roadmap, `concepts.md` and git history | per app | yes | the bootstrap asks who the app is | fixed in 1.7.0 for new apps (`./oliva init`); existing apps: `init --adopt` |
| X1 | Apps on 1.5.1 run on publicly known secrets | measured: `.env.backend` of both older apps. No app is in production | until each app syncs 1.6.0 | no since 1.6.0 (`env check`) | sync, when the app is next worked on | accepted |
| X2 | An app with no `origin` has no CI and no alerts, and `doctor` shows **Oliva's** last CI run as if it were the app's | measured: the third app has only `oliva-upstream`; in run 1 the newborn app's `doctor` printed Oliva's green run | per app | yes | `doctor` reads CI from `origin` only, and says when there is none | fixed in 1.7.0 |
| X3 | An app can be born between releases | measured: the README clones `main`; the third app is three commits past `v1.5.1` and reports 1.5.1. Sync is unaffected (drift uses the merge base) | per app | yes | the README clones a tag | fixed in 1.7.0: apps are born from the `release` branch, which only holds released states |
| X4 | Oliva carries known CVEs: 14 Symfony advisories (fixed in 7.4.23, installed 7.4.21) and HIGH/CRITICAL with a fix in four of five base images | measured, run 2 | until the next deps cycle | no | `deps update` (Symfony is inside the range) and image bumps: caddy 2.11.9, FrankenPHP 1.13.5 | fixed `38d9422` (1.6.1): Symfony, caddy, FrankenPHP. The rest waits on upstream images: accepted |
| X5 | The first integration test of a new app fails, twice | measured, run 1: a `WebTestCase` needs `KERNEL_CLASS` (no `.env.test` ships), then the `app_test` database does not exist. `verify` goes red without naming either fix. Across the three apps: 0 kernel or web tests in 22 test files | per app | no, but the fix is not named | ship `.env.test`, create the test database in `verify` and CI, and a web test of `/health` as the example | fixed in 1.7.0 |
| X6 | The README's "Backend API" URL answers 404 | measured, run 1: `http://localhost:80/api` has no route on a fresh app | per app | yes | point it at `/health`, or drop the row | fixed in 1.7.0 |
| X7 | A release can ship with known advisories | measured, run 2: `release.sh` does not run the audit and CI has no `composer audit`. 1.6.0 was published on 2026-11-14 with 14 Symfony advisories dated 2026-11-04 | every release | yes | `release.sh` refuses, or asks, when the audit is due or red | fixed in 1.7.0 |
| T9 | The audit answers in 1,030 lines with no summary | measured, run 2: one verdict line at the end; severity is blank on every composer advisory; nothing says "one `deps update` fixes 14 of these" or which image findings are new since the last audit | every audit (7-day cadence) | no | a closing table: layer, count, fix available, new since last run | fixed in 1.7.0 |
| X8 | The Dependabot signal disagrees with itself | measured, run 2: every push prints "2 high" while the alerts API lists 0 open (4 fixed). Not investigated | every push | no | find out which one is stale | closed: the banner stopped with the 1.6.1 push; cause not established |
| X9 | The live demo stopped publishing in 1.6.0 and kept answering `{"ok":true}` | measured 2026-11-15: `live.php` signed with the old public Mercure key written in the file; one event posted, zero delivered. The README still said it "shows Mercure working out of the box" | every app since 1.6.0 | yes | publish through the configured hub | fixed in 1.7.0: the endpoint is a controller under `/api/live` |
| X10 | An app with queues in production has no worker: messages pile up and nothing handles them | measured 2026-10-23 (one app's prod stack with `queues,cron` resolves without a worker) and 2026-11-17; the README told apps to edit a file Oliva owns | every app with queues in production | yes | the worker in the base stack, guarded | fixed `b4f4cef` (worker in every environment) and `4e7cbfc` (deploys abort when routed messages have no worker) |
| X11 | Every non-HTTP container of the backend image is `unhealthy`: the production scheduler, silently | measured 2026-11-17: the image's healthcheck curls FrankenPHP's admin port, absent there (exit 7); the deploy does not `--wait` | every production stack with `cron` | yes | a healthcheck of their own | fixed `b4f4cef` |
| X12 | A worker consumes whatever its vhost holds: staging consumed production's messages | measured 2026-11-17 on a local shared-infra setup: `.env.staging.example` separated the database and inherited the broker; every app inherits the same queue names, so apps on `/` collide too. Latent until a production worker existed | every app with queues on shared infra | yes | a vhost per app and environment, guarded | fixed `198ee7f` (template, runbook) and `4e7cbfc` (deploys abort) |
| X13 | A client can choose its own IP when it reaches the gateway from a private address | measured 2026-11-19 in dev: the host reaches the gateway from the bridge address (172.19.0.1, private); `trusted_proxies private_ranges` keeps a forged `X-Forwarded-For: 6.6.6.6` and Symfony reports `6.6.6.6`. The pre-1.9.0 frontend had the same directive, but the backend trusted nothing, so it had no effect there. In production with Docker's iptables DNAT the peer is the real public address and the header is replaced; with the userland proxy (IPv6 without ip6tables, hairpin) the peer is the bridge address again. Not measured on a host | standalone production without an edge, IPv6 or userland proxy | yes | standalone production narrows `GATEWAY_TRUSTED_PROXIES` (nothing trusted when no edge exists); shared infra keeps private ranges | open |
| X14 | The worker and the scheduler cannot publish to Mercure | measured 2026-11-19: they load `.env.backend`, whose `MERCURE_URL=http://localhost/.well-known/mercure` points at their own container, where no hub runs → `Failed to send an update.`; a handler that publishes ends in the failure transport. Latent since 1.8.0 (the production worker) | every app that publishes from a message handler or a scheduled command | partly (the worker logs it; nothing in verify) | the hub as its own service, reached by name, and publishing through a relay | planned: E-unbundle-roles phase 2 |
| X15 | `env check` computes a gateway-upstream REPLACED for the frontend/gateway slot but never shows it | measured 2026-11-19 (phase-3 probe): a born app pointed `GATEWAY_FRONTEND_UPSTREAM` at a plain nginx; `/` served nginx and `/api`,`/health` still reached the backend, but `env check` printed no `frontend REPLACED`. The slot has no manifest variables, so it never entered the output list, though REPLACED was computed | any app replacing the frontend/gateway slot | yes (the replacement works, but Oliva stays silent about it) | surface a replaced slot even with no manifest vars | fixed 2026-11-19 (env-check appends replaced slots to the output order) |
| X16 | The backend is two coupled roles behind one service, and only the HTTP one is replaceable | measured 2026-11-19 (phase-3 probe): a non-PHP impostor (caddy) behind `GATEWAY_BACKEND_UPSTREAM` honored the contract — `/health` JSON, `/api`, `/` all served through the gateway with the PHP `backend` stopped. But everything else binds to the `backend` service and the FrankenPHP image, not the gateway contract: migrations (the PHP entrypoint; the DB schema would never exist), `verify` PHP steps and `doctor` (`docker compose exec backend`), `deploy-staging` fixtures (`docker exec <app>-backend-1`), and the worker/scheduler/realtime-relay all build from `./backend`. owned-paths keeps syncing `backend/Dockerfile` and `backend/frankenphp/` | any app replacing the backend with a non-PHP server | yes (the API swap looks clean; the rest silently still assumes PHP) | split the backend's HTTP contract from the PHP lifecycle (migrations/tooling) — roadmap item 3 (service flags / backend lifecycle) | in progress: E-backend-slot. Phase A (1.11.0) moved migrations to a one-shot `migrate` service, made `/health` the healthcheck and provisioned the JWT keys outside the image; tooling, ownership and declared replacement are phases B and C **Fixed (1.13.0), re-probed 2026-11-27:** a born app with `--backend=custom` (a Python backend) and an nginx frontend: migrations by its own `oliva-migrate`, `verify`/`doctor` slot-aware (named SKIPs), staging seeded by its `oliva-seed`, worker/scheduler/relay governed by the card's declarations and the gate, `backend/` never written by a sync (E6); no Oliva file edited |
| X17 | `sync.sh check` dies silently when upstream is far ahead, and `doctor` reports it as "not available" | measured 2026-11-19, `viri-engine` (1.5.1 → 1.10.0, 76 commits behind): `scripts/oliva/sync.sh check` printed nothing and exited 141; `doctor` showed `(no disponible: salió 141)` under "sync check", which reads as a network problem. `bash -x` ends at `oldest=$(git log --reverse --format=%cs HEAD.."$UP" \| head -1)` (`sync.sh` line 105): `head -1` closes the pipe, `git log` gets SIGPIPE, `set -euo pipefail` (line 20) turns the 141 into the exit of the assignment and `set -e` kills the script before the first `echo`. Minimal repro, 5 of 5 runs: `bash -c 'set -o pipefail; o="$(git log --reverse --format=%cs <rev>..oliva-upstream/release \| head -1)"; echo rc=$?'` with an 80-commit range → `rc=141`. Still present in 1.10.0 (same line in `oliva` `main`). The `behind == 0` branch returns before it, so an up-to-date fork never sees it | every `check` of a fork that is behind by enough commits (the case where `check` matters most; it is the first command of the session) | yes: no output, no message; `doctor` hides it behind a generic label | read the first line without closing the pipe early: `... \| sed -n 1p` instead of `... \| head -1` (sed consumes all the input, so `git log` never gets SIGPIPE); audit the other `\| head` uses under `pipefail` in `scripts/` (`sync.sh` line 173 has `\| head -12`); make `doctor` say what an exit code means (141 = SIGPIPE) or print the last stderr line instead of `salió N`; a test that runs `check` against a fixture upstream 80 commits ahead | fixed 2026-11-20 (1.11.0): every `\| head` in scripts/ is `sed -n` (11 lines), a CI job (`shell-pipes`) forbids new ones, `doctor` names the signal. Reproduced 5/5 on an 80-commit fixture and on a copy of the first app (83 behind, rc 141); after the fix rc 0 with its report. An app on an older Oliva still runs its own old `check`: its `start` works (measured), the note says so |
| X18 | A relay killed mid-publish leaves its update stuck for an hour | measured 2026-11-20 (E-backend-slot step 1): hub paused, an `Update` dispatched, the relay SIGKILLed during its POST. The `messenger_messages` row stays with `delivered_at` set; the restarted relay does not take it again until the Doctrine transport's `redeliver_timeout` (3600 s, Messenger's default, read in `doctrine-messenger` `Connection.php`). In the measured run the POST had already reached the hub, so the event arrived, and would arrive **again** an hour later; had it not, it would arrive an hour late. Since 1.11.0 (`pcntl`) a graceful stop never leaves this: only a crash, an OOM kill or `docker kill` | apps with the `realtime` profile | yes: nothing logs the stuck row | a `redeliver_timeout` on the `realtime` transport sized above the relay's longest handle (its HTTP timeout), e.g. 300 s, measured; or a `doctor` line for rows delivered long ago | fixed (1.12.1): `redeliver_timeout: 300` on the `realtime` transport; measured, a row delivered 100 s ago stays, one delivered 400 s ago is taken by the restarted relay at once |
| X19 | A Symfony cache compiled in the same second as a later config edit stays stale | measured 2026-11-20 (E-backend-slot step 7): Symfony's `ConfigCache` compares mtimes in whole seconds and counts an equal second as fresh. Dev worker mode recompiles right after each edit, so a config file saved in that same second, after the compile, is never read: 9 of 30 rapid code+YAML edits served the old value, and a later `touch` does not help (no watcher event). Exists in classic mode too (observed once in 17). Since 1.11.0 `doctor` and `verify` detect it to the nanosecond (10/10 true positives, 0 false over 44 runs) and print the fix; nothing heals it on its own | every app in dev, most of all an agent editing several files in one second | partly: loud only when someone runs `doctor`/`verify` | heal it at worker boot: a dev-only `auto_prepend_file` (Oliva's `20-app.dev.ini`) that, once per worker start, drops a compiled cache whose second equals a tracked file's second, so the next compile is unambiguous (a false positive costs one recompile, never a wrong answer). Measure the recompile cost before deciding | mostly fixed (1.12.1): dev-only `auto_prepend_file` drops a cache saved in the same second as a tracked file, once per worker start; measured on rapid code+YAML edits, stale answers fell from 25/40 to 2/40 and 3/80 (an edit landing between the heal and the compile is left; `doctor`/`verify` still detect it) |
| X20 | The default backend answers its own errors in HTML, where everything else on `/api` is JSON | measured 2026-11-20 (E-backend-slot phase B, step 5) on the `prod` image: `GET /api/nope` → `404 text/html`, Symfony's "An Error Occurred" page, with and without `Accept: application/json`. The default ships no `symfony/serializer`, so the error renderer is HTML. The gateway's own 502/503/504 on the same routes are JSON since 1.12.0 (`{"error":…,"status":…}`), so a frontend gets two shapes. The contract's error-envelope clause is recommended and says the default does not meet it | every app, every error a frontend has to parse | yes: a frontend that calls `res.json()` on an error throws a parse error instead of showing the message | the default renders `/api*` errors as the gateway's envelope (an exception listener or an error renderer for JSON). Decide first which file it lives in: `backend/src/` is the app's, so an Oliva-owned place, or a new owned file in `src/` like `HealthController` | open |
| X21 | `deploy.sh` stops the running stack before it builds the new one: any build failure leaves the app down | read 2026-11-20 (E-backend-slot phase B, step 8): `deploy.sh` runs `down` (line 108), then `up -d --build --wait`. A build that fails (the network, a registry, a broken Dockerfile, a base image pulled away) fails after `down`, with nothing serving. 1.12.0's `build_guard` stops before `down` on the two causes it can see statically (a target the Dockerfile lacks, a missing `oliva` context); the class stays. `deploy-staging.sh` has the same order, with disposable data | every deploy whose build fails | no: the deploy fails loudly, but the outage it causes is the damage | build first (`compose build`), then `down`, then `up --no-build --wait`: a failed build leaves the old stack serving. Measure the extra time and the disk the second set of images needs on a small VPS | fixed (1.12.1): both deploys build first, then `down`, then `up --no-build --wait`; measured in the shared-infra simulation with a Dockerfile broken on purpose: the new script aborts with the old stack serving, the old one leaves the app down |
| X22 | The image audit always ends red: Trivy is asked to scan an image called `prod` | measured 2026-11-26 (deps cycle): `deps.sh audit`, `report` and `scan-images` print `unable to find the specified image "prod"` (Trivy FATAL, then the `prod` row of the summary and `prod → (sin datos)` in `report`). Cause read in `base_images` (`deps.sh` line 110): its `awk` drops a `FROM` whose source starts with `frankenphp_`, `base` or `builder`, and the stages were renamed in 1.12.0 (`4a07a66`): `backend/Dockerfile` line 265 is `FROM prod AS staging`, a stage of its own, which the filter no longer recognises, so `prod` is listed as a registry image. Before the rename the stage was `frankenphp_prod` and the prefix caught it. `scan-images` exits 1 on every run, with or without real findings. The real base images are all scanned (frankenphp, caddy, mercure, node, pgvector, rabbitmq); nothing is missed, the verdict is what is lost. CI runs it as `scan-images \|\| true` (`ci.yml` line 372), so it shows nowhere | every `audit`, `report` and CI run since 1.12.0 | yes: the closing line `!! Trivy reporta CVEs en imágenes base` is true even on a clean day, so it stops carrying information | take the stage names from the same Dockerfile instead of a prefix list (`awk` collects every `AS <name>` and drops a `FROM` whose source is one of them); a test with a fixture Dockerfile that has `FROM prod AS staging`; Same class as X17: a filter written for one naming that nobody re-ran when the names changed | fixed `9f1dfde`: `dockerfile_external_refs` reads each `AS <name>` and drops a `FROM` whose source is a stage declared earlier; `scripts/oliva/tests/deps-base-images.sh` (a fixture with every shape plus the real Dockerfiles; fails on the old code with `prod` leaking, passes without Docker) runs as CI job `deps-script`. The `\|\| true` on `scan-images` in CI stays: the real findings (frankenphp, pgvector, node) still exit 1, so removing it would turn CI red on CVEs waiting on upstream, a separate decision |
| X23 | `verify` reads `GATEWAY_PORT` from the shell, never from `.env`: a second app's `verify` tests the first app's gateway | read 2026-11-27 (E-backend-slot phase C, step 6): `do_gateway` and `do_mercure` use `${GATEWAY_PORT:-80}` of the calling shell; `verify.sh` does not load `.env`. The guide tells a second app to set `GATEWAY_PORT` in ITS `.env`. With both apps up, the second app's `verify` curls `:80`, the first app's gateway, and can pass on the wrong app | anyone running two apps in dev | yes: a PASS that tested another app | read the published port from Compose (`docker compose port gateway 80`) instead of the variable | fixed (1.13.0): `verify` asks Compose for the port its own gateway publishes; measured twice with another app on `:80`: with the app's gateway stopped, the old `verify` PASSED (it tested the other app) and the new one FAILS; with the gateway back, PASS on `localhost:<its port>` |
| X24 | Every backend-image service receives the whole `.env` | read 2026-11-27 (E-backend-slot QC8, O5): the services built from `backend/Dockerfile` get `.env` and `.env.backend` as `env_file`, so a custom backend receives `APP_SECRET`, `JWT_PASSPHRASE`, the Mercure keys and `CADDY_*` it does not use, and the default's worker or scheduler gets every secret too. `env check` already keeps secrets away from the frontend, the gateway and the hub | every app | no: nothing fails, it is more access than needed | per-service environment (least privilege): each service gets the variables of its slot; needs a design for how an app adds its own | open |
| X25 | A second checkout named like the app shares its project name: images overwritten, volumes attached, no warning | measured 2026-11-27 (E-backend-slot phase C, E8): `git clone ~/viri-engine <scratch>/viri-engine` and `./oliva verify` there. The project name is the directory's name, so the copy's build retagged the real app's `viri-engine-backend:dev`/`:prod` and `viri-engine-frontend:prod`, and its `up` created containers on the real `viri-engine_db_data` volume (they never started: `up` failed for another reason). `assert_project_owned_here` (`project-guard.sh`) only looks at running containers, and `verify`/`up` do not call it | anyone who copies an app to try something (Oliva's own method says to), or keeps two checkouts | yes: the real app's next `up` would run the copy's image; with the volume, the copy migrates the real app's data | a guard in `doctor`/`verify` before `up`: a volume or image of this project name whose containers (or the volume's last user) were in another directory, read from Compose's labels (`com.docker.compose.project.working_dir`); and the method says to give a copy its own `-p` | open |
| X26 | The `GATEWAY_*_UPSTREAM` knobs that `.env.example` documents never reach the gateway | measured 2026-11-27 (phase-3 probe re-run, E-backend-slot step 10): `GATEWAY_FRONTEND_UPSTREAM=probe-nginx:80` in `.env` → `/` still served Vite, and `env check` (truthfully) reported no REPLACED. The gateway has no `env_file` on purpose (no secrets), no overlay interpolates the three `GATEWAY_*_UPSTREAM`, and dev pins `GATEWAY_FRONTEND_UPSTREAM: frontend:3000` in `environment:`. They only work in a compose file of the app's own (what the 2026-11-19 probe did). Since 1.9.0 | anyone replacing a slot by the documented knob | yes: the setting is ignored and nothing says so | interpolate them in the overlays (`${GATEWAY_BACKEND_UPSTREAM:-backend:80}`, and per environment for the frontend: `:3000` dev, `:80` prod), or correct `.env.example` to say where they go; plus `env check` warning on a `GATEWAY_*_UPSTREAM` in `.env` that the gateway does not resolve | fixed (1.13.0, E-backend-slot step 10b): the base compose file interpolates the three knobs into the gateway, staging reads `STAGING_GATEWAY_*`; `env check` stops a deploy on an upstream that goes nowhere and warns when a knob loses. Measured (`tests/gateway-upstreams-live.sh`): the same `.env` line reaches a probe in dev, standalone prod and through `deploy.sh` on shared infra, and the 1.12.1 compose files ignore it (negative control); `frontend:3000` in a production `.env` stops the deploy with the old stack serving |
| X27 | An app cannot run a service of its own inside the production stack | read 2026-12-02 (E-backend-slot step 10b): `deploy.sh` and `deploy-staging.sh` pass a fixed list of `-f` files, and the four production overlays are Oliva's (`owned-paths.txt`); the only compose file an app edits is `docker-compose.override.yml`, dev only. The Q5 probe replaced the frontend with an nginx of the app's own in dev; the same is impossible in production without editing an Oliva file. The gateway knobs (X26) can only point out of the stack there | any app that needs one more service in production (its own frontend server, a sidecar, a worker of another language) | no: the path does not exist, and nothing says so before trying | an app-owned overlay the deploys pick up when present (e.g. `docker-compose.app.yml`), checked by the same guards (bind mounts, env, image gate) | open |
| X28 | A gateway upstream receives the client's `Host` header, not its own name | measured 2026-12-02 (`tests/gateway-upstreams-live.sh` L7): a probe behind `GATEWAY_FRONTEND_UPSTREAM` saw `Host: localhost:18080`, and whatever the client sent; Caddy's `reverse_proxy` passes it through. A service that routes by `Host` (most shared hostings and platforms) answers 404 or another site. Oliva's own backend needs the real `Host` (trusted hosts, absolute URLs), so the default must stay | an app pointing a knob at a hosted service | partly: documented in the agent guide and `.env.example`; nothing checks it | a per-slot option (`GATEWAY_*_UPSTREAM_HOST`) that sets `header_up Host` for that route only | open |
| X29 | The conformance verdict never applied again on Docker's containerd image store | measured 2026-12-02 (1.13.0's first CI run, job `custom-backend`, GitHub's ubuntu-26.04 runner): `./oliva conformance` wrote CONFORMANT for the image ID, `verify` rebuilt from cache and got another ID ("not tested for THIS image"). Reproduced locally in a Docker-in-Docker daemon with the containerd snapshotter: the ID changes on every cached build (the index carries a provenance attestation with timestamps); the classic store, used on the maintainer's machine, keeps it stable, which hid it | every run of `verify` on a host with the containerd store; every CI run of an app with its own backend | no: a permanent false warning, which teaches to ignore it | tie the verdict to the image's layers and config, not its ID | fixed (1.13.1): `oliva_image_identity`; `tests/image-identity.sh` on both stores, the ID-only reader red on containerd |
| X30 | `./oliva conformance` tested another image than `verify` when `COMPOSE_PROJECT_NAME` is set | measured 2026-12-02 (1.13.0's first CI run; reproduced locally with `COMPOSE_PROJECT_NAME=oliva-ci tests/custom-backend/ci.sh`): conformance unset the variable to keep its harness hermetic before building the app's prod image, so it built `<dir>-backend:prod`; `verify` built `oliva-ci-backend:prod`. Oliva's CI workflow, which apps inherit, sets that variable | every CI run of an app with its own backend; any shell exporting it | no: the same permanent false warning as X29 | build the app's image under the caller's project name, keep the harness hermetic | fixed (1.13.1): `app_dc` in `conformance.sh`; `ci.sh` with and without the variable |
| X31 | Oliva's `frontend` has no healthcheck, so `up --wait` cannot tell it running from crash-looping | measured 2026-12-02 (phase D, M11) on a generic service: with `restart: unless-stopped` and no healthcheck, a container exiting at once in a loop passes `up --wait` as `Healthy`, rc 0; with a healthcheck the same loop is `unhealthy`, rc 1. The production `frontend` has none (neither in compose nor in its image). Not run on the frontend itself | every deploy (they use `up --wait`) | yes: a deploy green with the frontend down | a healthcheck for the frontend, and the rule for every service of a stack (layer services included, phase D) | open |
| X32 | Every guard returns 0 on a stack Compose cannot resolve | measured 2026-12-02 (phase D, M4): broken YAML or an invalid project (`profiles: [never]` on `backend`): `env check` prints "could not resolve … not checked" and returns 0 (`env-check.sh:212`), the queue, realtime, build and bind guards print nothing. A deploy then stops at `build`, before `down`, saying "the build failed" | any deploy or `verify` with an invalid compose file | no (the build step stops it) but misleading: the message does not name the file | an unresolvable stack is an error naming the files, in the first guard | fixed on `feat/backend-slot-d` (phase D step 2, `42cd9fb`): `env_check` returns 1 quoting Compose's error and naming the YAML file that does not parse; the queue, realtime, bind and backend guards fail too (proven: `tests/app-layer-live.sh` L6). Still returning 0, by design, the post-`up` callers: `cron_guard` and `run_upgrade_guards` (warnings after the stack is up) |
| X33 | `sync.sh start` dies silently after the merge in every default-backend app on 1.13.x | measured 2026-12-02 (phase D, M9): a born default app on 1.13.1 synced to a synthetic 1.13.2 (one doc line): rc 1, the log ends at git's merge summary; a custom app: rc 0, "merge LIMPIO". `slot_paths_custom` (sync.sh:83) returns the status of its last `[[ … == custom ]]`, false for a default app, and `rows="$(slot_paths_custom)"` (sync.sh:101) exits under `set -e`. Skipped: the identity rule's amend into the merge commit, the override notice, the next steps. `tests/sync-slot-rule.sh` does not see it: `sync_to` ignores the exit code | the next sync of every default app that reaches 1.13.x | yes | `return 0` at the end of the function (or `|| true` on the assignment); the suite asserts rc 0 and the final line | fixed (1.13.2): `return 0`; `tests/sync-slot-rule.sh` asserts rc 0 and the last step in default and custom apps (4 checks red without the fix, among them a "no notice" that held only because the sync had died) |
| X34 | A deploy pulls images only after `down` | read 2026-12-03 (phase D, OD4): `deploy.sh` builds before `down` (X21) but never pulls; `up -d --no-build --wait` after `down` pulls whatever image is missing on the host (Compose's default policy, `missing`). A tag that does not exist, a registry down or rate-limited, a private image without login: the old stack is already gone. Today it happens when Oliva bumps a pulled image (`pgvector/pgvector:pg${POSTGRES_VERSION}`, `rabbitmq`); with phase D, on the first deploy of every service an app pulls. Not reproduced | every deploy that introduces a new pulled image | no (`up` fails loudly), but after `down`: the app is down | `docker compose pull --policy missing --ignore-buildable` before `down` (both flags exist on 2.26.0; the same images `up` would pull, nothing re-pulled); the deploys abort on a failed pull with the old stack serving | open, 1.14.0 (phase D, OD4) |
| X35 | On shared infra a name can resolve to another app's container | measured 2026-12-03 (phase D, M19, a busybox model of the topology on Docker 28.3.3 and 29.4.2; not on a real host): a container on its app network and a shared one is answered from the first network **in name order** that has the name. `data_net` sorts before every project named after `d` (`ong`, `finanzas-ong`, `viri-engine`), `proxy_net` before every one after `p`. For such an app, code running in `worker`, `scheduler`, `realtime-relay`, `backend` or `migrate` (all on `data_net`) that calls `http://backend` reaches every app's and every staging's backend, round-robin; a container of any app joining `data_net` as `pdf` takes `pdf` over for all of them; a pre-1.9.0 app's frontend on `proxy_net` (bare `frontend`) next to a newer app named after `p` would answer that app's gateway. Today no Oliva component resolves such a name: latent, kept by an invariant written nowhere | every shared-infra host with two apps, or an app and its staging | yes | shared networks per project (infra connects `postgres`/`rabbitmq` to `<project>_data` and the edge to `<project>_edge`), so a shared network holds one project and infra; and/or a check where the agent acts: from each service on a shared network, Oliva's service names resolve only to this project's containers | open: the check in 1.14.0 (phase D, OD7); the per-project networks with the `oliva-shared-infra` kit |
| X36 | Staging runs on production's secrets and JWT key pair | read 2026-12-03 (phase D, OD8) and checked on the resolved `config` of both stacks from one checkout (hashes compared, no value printed): `APP_SECRET`, `JWT_PASSPHRASE`, `MERCURE_JWT_SECRET`, `MERCURE_PUBLISHER_JWT_KEY` identical; both backends mount the same `./secrets/jwt`. `.env.staging.example` overrides only `APP_ENV` and `DATABASE_URL`; the key pair comes from `prod.yml`'s mount, which `.env.staging` cannot change. So a token signed by staging (seeded data, testers, weaker exposure) verifies in production, and is accepted for any identifier production also has; the same for Mercure subscriber tokens and anything `APP_SECRET` signs. Not exercised end to end (no host) | every app with a staging stack | yes | staging gets secrets of its own: generated by `env init` into `.env.staging`, its own key pair (`secrets/jwt-staging`) mounted by the staging overlay; `env check` errors on a staging secret equal to production's | open, 1.14.0 (phase D, OD8) |
| X37 | `cmd \| grep -q` under `pipefail` can be false although grep matched | found 2026-12-03 (phase D, steps 1-2): the cause of three false results while writing the phase's code (a guard function ending on a false `[[ ]]`, `docker compose config` exiting non-zero, a pipeline in a test), each caught by a 💥 run under `set -euo pipefail`. Two paths: the left side exits non-zero and `pipefail` returns its code; or grep -q closes the pipe early and the writer dies of SIGPIPE (141, X17's mechanism). The failure is silent and points the safe-looking way: a guard reports nothing. 7 such pipes in the product today (upgrade-guards.sh:60,114, verify.sh:198, sync.sh:64, env-check.sh:270,499,545) work only because their output fits the pipe buffer | any guard or check written with the pattern | yes | capture first (`grep -q … <<< "$(cmd)"` or `[[ "$out" == … ]]`); CI job `shell-pipes` forbids `\| grep -q` in `scripts/` and `oliva`, as it forbids `\| head` (X17) | open: first item of the next session, before phase D step 3 |

## What varies between apps

Read-only measurement, 2026-11-14. Input for roadmap item 3. *Chosen* means the
app did something to have it (code, config, a line in a file); *inherited* means
it is there only because Oliva ships it.

| | finanzas-ong | crypto-pulse | the third app |
|---|---|---|---|
| Messenger / RabbitMQ / worker | inherited, unused | **chosen** (4 classes, `queues` profile) | inherited, unused. Queues avoided on purpose, because of the missing production worker |
| Cron | **chosen** (2 tasks) | **chosen** (4 tasks, `cron` profile) | inherited, unused |
| Mercure | **chosen** | **chosen** | inherited, unused |
| pgvector | inherited, unused | **chosen** | inherited, unused |
| PHP extensions | **chosen** (`bcmath`) | none | **chosen** (`bcmath`) |
| Extra dev services | **chosen** (mailpit) | none | none |
| Integration tests | none | none | none |
| Live demo | inherited, never removed | inherited, never removed | inherited, never removed |
| `AGENTS.md` | Oliva's plus 44 lines | rewritten (119+/295−) | Oliva's, untouched |
| `README.md` | rewritten | rewritten | Oliva's, one line changed |
| `agent-commits.md` | Oliva's entries plus its own | Oliva's entries plus its own | Oliva's entries plus its own |
| `origin` remote / CI | yes | yes | no |

Three readings:

1. **Every optional service is chosen by at least one app and inherited unused by
   at least one.** That is the case for install-time flags, and it is now measured
   rather than assumed.
2. **What every app changes is its identity** (`README.md`, `AGENTS.md`, its own
   log), and those are exactly the files that conflict on every sync.
3. **Nobody chose the demo, and nobody removed it.**

## Triage

Ranked 2026-11-14 by frequency × cost, silent ones first. Three apps and one
maintainer: this orders the pain, it does not prove generality.

**A. Small, and silent or wrong today. One batch, no design needed.**

| Order | Entry | Why here | Size |
|---|---|---|---|
| 1 | X2 `doctor` shows Oliva's CI in an app with no `origin` | a green that belongs to someone else, in the tool meant to be trusted | a few lines in `oliva` |
| 2 | X7 a release does not gate on the audit | it already happened once (1.6.0) | a few lines in `release.sh` |
| 3 | X5 the first integration test fails twice | zero integration tests in three apps is the measured consequence; also gives Oliva its first real test | `.env.test`, test database in `verify` and CI, one example test |
| 4 | X6, X3, T8 README: 404 URL, clone a tag, a "first feature" section | first contact of every new app | docs |
| 5 | T9 the audit has no summary | paid every 7 days, by whoever reads 1,030 lines | a closing table in `deps.sh` |

**B. The birth of an app. One epic, and the first slice of roadmap item 3.**

S3, T2, T3 and S1 are one problem: an app is a clone of Oliva, so it starts with
Oliva's name, log, roadmap and demo, and pays for it in conflicts on every sync.
A birth step that resets identity (an empty log, an `AGENTS.md` split into
Oliva's part and the app's, the demo and Oliva's own docs left behind) removes
the two conflicts that happen on *every* sync, and it is the smallest honest
version of `oliva new`: no service flags yet, only "who is this app". X3 (born
from a tag) and X2 (no `origin`) land in the same step.

**C. Dev ergonomics. Each needs a decision, none is urgent.**

| Entry | Open question |
|---|---|
| T4 two apps cannot be up at once | host ports from variables, or no published ports by default |
| T7 root-owned files on the host | run dev containers as the host user: touches the entrypoint and every mount |
| T5 stale baked files | mount more, or have `doctor` compare; X5's fix needs one of the two for `.env.test` |

Shipped in `a451b3d` (2026-11-17): T4 host ports from variables, T7 dev containers
as the host user, T5 split by class (mount the config file, compare the build
inputs). The three decisions were taken with the maintainer.

**D. Waits for item 3, as planned.** S2 (unused services shipped). The
queue-slot epic belongs here too: one app uses queues, none is in production, and
it should be built as a slot the birth step can leave out, not before it.

The queue slot did not wait (2026-11-17, `4e7cbfc` and before): a silent failure is a
bug in Oliva, and building it behind the `queues` profile keeps it a slot the birth
step can leave out later. Its gates found X11 and X12. S2 still waits for item 3.

**Accepted.** X1 (apps on old secrets, not in production), T6 (upgrade actions:
keep preferring guards), the residue of X4.

**Recommendation.** Batch A (done, shipped in 1.7.0; except X3, which moved to epic B: cloning a tag leaves a detached `HEAD`, and the birth step is where the starting point is chosen), then epic B. The exit criterion of the
friction-log epic is met: one clean-room run and the table above.

## Runs

### Run 1 — clean-room bootstrap, 2026-11-14

A throwaway app cloned from GitHub (`9ab188d`, one commit past `v1.6.0`),
following "Start an app on Oliva" in the README literally, without an `origin`.
Then a first entity, endpoint, migration and web test, `./oliva verify`, and
teardown. Build cache was warm, so build times are a floor, not a cold start.

| Step | Time | Result |
|---|---|---|
| `git clone` + remote rename | 1.5 s | ok |
| `./oliva env init` | 0.1 s | ok, every secret generated, nothing asked |
| `docker compose up` (as `-d --wait`) | 44.6 s | ok, three services healthy |
| `./oliva doctor` | 3.2 s | ok; CI line wrong (X2) |
| URLs of the README table | — | frontend, `/health`, Mercure ok; `/api` 404 (X6) |
| `doctrine:migrations:diff` + `migrate` | 0.8 s | ok; file owned by root (T7) |
| First web test | — | failed twice (X5); 2 undocumented steps to get it green |
| `./oliva verify` | 39 s | `FAIL phpunit` (X5), every other step passed, prod build included |

Worked the first time with no human decision: environment, first boot, health,
realtime, migrations, schema check, production build. Human decisions up to a
running stack: none. Undocumented steps up to a green test: two.

Confirmed from the inside: S3 (the new app carries 91 KB of Oliva's
`agent-commits.md` and Oliva's `AGENTS.md`), S1, S2.

Not covered by this run: a cold build, a production `up`, the frontend dev
loop, staging, and two apps up at once (T4).

### Run 2 — security pass on Oliva, 2026-11-14

`./oliva deps audit` on `main` + the Dependabot alerts API. About 2 minutes.

| Layer | Result |
|---|---|
| Composer | **14 advisories in 9 Symfony packages**, all published 2026-11-04, all fixed in 7.4.23 (installed: 7.4.21, constraint `7.4.*`) |
| Yarn | 0 in 255 packages |
| `caddy:2.11.7` | 3 in the OS (1 critical, brotli), 7 in the caddy binary; 2.11.9 exists |
| `dunglas/frankenphp:1.13.4` | 60 in the OS (59 are kernel headers, `linux-libc-dev`), 1 in the binary; 1.13.5 exists |
| `node:24-slim` | 6, in npm's own packages (build stage only) |
| `pgvector/pgvector:pg15` | 26 in `gosu` (Go stdlib); no newer pg15 tag was checked |
| `rabbitmq:4-management` | 0 |
| PHP runtime | 8.3.36, current |

Nothing here is exploitable through an app that is not deployed, and none was
fixed during the run. Findings about the tooling itself: X7, T9, X8.

### Run 3 — clean-room birth with `./oliva init`, 2026-11-15

A scratch copy of Oliva cut three fake releases; a throwaway app was cloned from
its `release` branch, initialized, given a first feature, and synced twice.
Build cache warm. Same shape as run 1, to compare.

| Step | Run 1 | Run 3 |
|---|---|---|
| Clone | ok; the app holds Oliva's README, `AGENTS.md`, log, roadmap | ok; none of those are there |
| Birth | by hand: rename the remote, `env init` | `./oliva init "My App"`, 0.3 s: remotes, four identity files, demo out, marker, `.env`, first commit |
| First `up` | 44.6 s | 55.5 s |
| `doctor` | showed Oliva's CI as the app's | names the app, says it has no `origin` and no CI |
| First web test | failed twice, two undocumented steps | passed first time (the batch A fixes) |
| `./oliva verify` | `FAIL phpunit` | all steps pass, production build of the starter frontend included |
| Sync 1 and sync 2, after releases that changed Oliva's README, `AGENTS.md`, log, roadmap, a new epic, the guide and a script | not run; measured on real apps: identity conflicts every time | `merge LIMPIO` both times; brought the guide, the script, the version and the notes, nothing else |
| The app's log after it all | Oliva's entries plus its own | its own entry only |

Also checked: `init` twice refuses; `init` in Oliva's own repository refuses and
says to clone `release`. `init --adopt`, on scratch copies of the three real
apps after their first sync from `release`: an `AGENTS.md` still titled "Oliva"
was set aside and a new one written (two apps), an app's own `AGENTS.md` was
kept and given the import line (one app), nothing was deleted, and `doctor`
lists what is left to do by hand.

Found on the way: X9 (the demo had been silently dead since 1.6.0).

Not covered: a cold build, a production `up`, staging, another agent than
Claude Code reading the split `AGENTS.md`, and the real crossing of the three
apps, which will be the first true test of the `UPGRADING.md` steps.
