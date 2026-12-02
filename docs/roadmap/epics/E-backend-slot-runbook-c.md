# Runbook — the backend slot, phase C (1.13.0): a replaced backend, declared

How to execute phase C of [`E-backend-slot.md`](E-backend-slot.md). Written for a session with no
memory of the planning, possibly run by a smaller model. **Read the epic first**: "Phase C step 0"
(inventory I1–I20, the C3 spike), "Decisions for phase C" (QC1–QC9) and every "QC… measurements"
section: they are the specification, and the measurements are the expected results. Phases A and B's
runbooks ([`E-backend-slot-runbook.md`](E-backend-slot-runbook.md),
[`E-backend-slot-runbook-b.md`](E-backend-slot-runbook-b.md)) are the model for method and tone.

Markers: **⚠** a dangerous point · **🔍 re-check** an assumption to measure before acting ·
**💥** a deliberate break that MUST turn red; if it stays green, the step is not done.

**Phase C in one line:** an app can be born with its own backend (`./oliva init --backend=custom`),
the state is declared and read by every tool, `sync.sh` stops carrying the default backend into it,
the guards that read PHP are replaced by checks on the image and on declarations, `verify`/`doctor`/CI
say out loud what is outside Oliva's net, the two declared clauses get probes, and a control backend
in Oliva's repository keeps all of it from rotting. **An app that keeps the default** gets the image
gate and the bind-mount checks (both measured on the default), and labelled upgrade actions.

**State:** implementation done: steps 0–9 and 6b (2026-11-27, results in the epic, "Phase C results"). Step 10 (the proof E1–E8, the three apps' rehearsal, the gate watch review, the release) waits for the maintainer. Decisions taken and pre-flight done on 2026-11-27, on `main` at 1.12.1 (not
pushed at that time). Branch to create: `feat/backend-slot-c`.

## Decisions already taken (do not reopen)

QC1–QC9 in the epic, each with its reasons. The short form, to keep in mind while coding:

| # | Decision |
|---|---|
| QC1 | `backend=custom`, **in the slot**: the app ships `backend/Dockerfile` and its code in `backend/`; compose does not change. The price is stated, informative and very clear. `external`/`remote` are reserved for later. Warn on today's hybrid (gateway upstream elsewhere, default backend still running and migrating) |
| QC2 | State in `.oliva-app`; card `backend/CONTRACT.md` (machine-read: `Status: pending\|done` per clause); conformance verdict in `.oliva/conformance-state` (gitignored, tied to an image). **Nothing silent** |
| QC3 | Birth removes `backend/` whole and `docs/examples/*.php.example`; scaffolds a **one-stage** Dockerfile (`app` + one-line aliases `prod`, `staging`, `dev`) that fails loudly until filled, the card, a clean `.env.backend`. Refuses `--demo`. `--adopt --backend=custom` only declares, and refuses when `backend/` is still the default |
| QC4 | `scripts/oliva/slot-paths.txt`; after every merge the replaced slot's paths go back to the app's pre-merge state, existence included; a file moved out of the slot is taken from Oliva; label part `slot: backend=default` |
| QC5 | Pre-`down` image gate for **both** backends (executables, seed absent from prod, `/health` without DB, SIGTERM); card declarations for queues/realtime/cron; `env check` skips Oliva's backend rows under custom; card severities. **Gate under watch** |
| QC6 | `SKIP <step> (backend=custom: outside Oliva's net)` + closing summary; health and mercure from the gateway container; UID via `/proc`; CI reads `.oliva-app`; hadolint non-blocking on a custom Dockerfile; recommended clause **`oliva-test`**, which the default fills |
| QC7 | Probes in staging/dev images only: `oliva-probe client-ip <peer> <xff>` (D1) and `GET /_oliva/slow?ms=N` (D2); two warnings (index.php trust; prod vs staging start command) |
| QC8 | Clean override written by `init` **with explanations in the file**; bind mounts in long syntax with `create_host_path: false`; `bind_guard`; overlays unchanged and documented |
| QC9 | Control backend `tests/custom-backend/` (project path) + CI job `custom-backend`; proof E1–E8; release 1.13.0 |

**Rule for every file `init` writes** (the maintainer's): it explains itself. Why it is there, what
to change, what happens if it is left as is, where the contract is. Informative, never discouraging.

## Pre-flight (done 2026-11-27, re-run in step 0)

| # | Question | Result |
|---|---|---|
| PF1 | With `create_host_path: false`, does any of Oliva's mounts rely on Docker creating its source? | Fresh clone, all four stacks, every profile: **only `secrets/jwt`**, which `env init` creates. After `env init`, all four pass. Safe for the default |
| PF2 | QC5 says `env init` makes no JWT pair for custom; QC8 makes the prod/staging JWT mount strict | **They collide**: a custom app's `up` would fail on the missing `secrets/jwt`. **Resolution, confirmed by the maintainer (2026-11-27): under custom, `env init` creates the empty directory `secrets/jwt/`, no keys.** `bind_guard` accepts an empty directory the user owns (B12) |
| PF3 | Can CI give birth to an app from a checkout of `main`? | `init` refuses on a clone of `main` (correct). It works after cutting the project paths and committing, like `release.sh` does. **⚠ `tests/custom-backend/` will be a project path: the cut deletes it. The CI job copies it from the original checkout, never from the cut clone** |
| PF4 | Do the three apps mount things of their own? | finanzas-ong, crypto-pulse: no. **viri-engine: `./plan/fixtures:/app/plan/fixtures:ro`** in the override's backend block (source tracked, so `bind_guard` passes), right where 1.13.0 rewrites the block in long syntax: expect a merge conflict there (E8) and name the case in the `[merge]` note |
| PF5 | Does `release.sh` accept a new label part? | No: `etiqueta 'slot: backend=default' no reconocida`, rc 1. Loud, as it should be; step 2 extends it |

## Method (every step)

1. One commit per step on `feat/backend-slot-c`, with its proof in the commit message.
2. Build it, prove the positive case, then **every 💥 of the step**, each one alone, restored after.
   A 💥 that does not turn red is a bug in the step, not in the test.
3. Results go to the epic, a new section "Phase C results", one table per step (ids `C1-…`).
4. **Never touch the real apps.** Throwaway copies under the session's scratch directory, **named
   differently from the app**: the project name is the directory's, and a same-named copy retags the
   app's images and attaches its volumes (friction X25).
5. Whatever a step teaches about a QC goes back into the epic's QC rows.
6. A prototype exists for steps 2, 3, 4 (sync rule, `bind_guard`, gate): it lived in a scratch
   directory and is gone. The epic has its specification and the implementation notes; rebuild
   from there, and re-run its measurements (M1–M6, B0–B16, G1–G15) as the first proof.
7. After the last step, **the whole battery again on the final code** (phase B found 8 silent
   failures that way).

**The shared-infra simulation** (E5, and every deploy test): a throwaway clone; external networks
`proxy_net` and `data_net` created by hand; a `pgvector/pgvector:pg15` container on `data_net` with
`--network-alias postgres` and a database provisioned for the app; `DATABASE_URL` pointing at it in
the clone's `.env`; profiles as the case needs. **⚠ `deploy.sh` deletes `*.md` and `docs/` of the
checkout it runs in: never run it in `~/oliva`.**

## Sensitive points: where something can fail silently, and what makes it blow up

| Point | Silent failure it could hide | 💥 that must turn red |
|---|---|---|
| Card parser | a card it cannot read counted as "all done" | delete the card; break its format (CRLF, a `Status: finished`, a clause heading renamed); each must be an error naming the line |
| Slot rule | an Oliva file landing in a custom `backend/` with no conflict (M1) | M1 with today's `sync.sh`; then add/add (Oliva and the app add the same path) keeps the app's |
| Slot rule cleanup | deleting the app's ignored files (`git ls-files --others` lists ignored ones) | a gitignored `backend/dev.local` must survive every sync |
| Gate | a parser or env mistake making it pass or fail for the wrong reason (G13's first run was a false negative from a raw env file) | G3–G11 on the final code; the default with no env (G15); a backend whose resolved `command:` differs from its image `CMD` (liveness must run the resolved one) |
| Gate in a deploy | a failure after `down` | in the simulation, a broken image: the gate stops the deploy and **the old stack still answers** `/health` through the gateway |
| Gate interrupted | leftover containers/networks | Ctrl-C during the gate: `docker ps -a` and `docker network ls` show nothing `oliva-gate-*` |
| `bind_guard` parser | reading nothing, so always passing | its bind count equals `jq`'s on the same config, for the four stacks (B0) |
| `bind_guard` criteria | missing nested Docker-made directories (B11's first run: 13 of 15) | Docker-made `config/` + `config/jwt/` must both be reported |
| `create_host_path: false` | a mount that relied on Docker creating its source | fresh clone + `env init` + `up --wait` for dev and prod, default and custom |
| `env check` under custom | silencing the app's own variables with Oliva's | a placeholder in the app's `env.manifest` secret is still an error under custom |
| Declarations | a backend that enqueues with no worker passing (I4) | `Uses queues: yes` with `queues` off aborts a deploy before `down` |
| `verify` under the default | the default suddenly showing SKIPs or losing a check | a default app's `verify` lists every step it lists today, plus the gate, and no SKIP that was not there |
| Probes | a probe present in the production image | put `oliva-probe` in the prod stage: the gate fails |
| D1/D2 | a probe that cannot fail | D1 with `SYMFONY_TRUSTED_PROXIES=0.0.0.0/0` and `127.0.0.1/32`; D2 against a server that exits at once on SIGTERM |
| CI job `custom-backend` | the fixture deleted by the release cut (PF3), so the job tests nothing | the job must fail if `backend/` of the born app has no `server`/`oliva-migrate` of the fixture |
| Three apps | 1.13.0 breaking one of them on sync | E8 on copies, `verify` green or every red explained and fixed in Oliva |

## Step 0 — branch and pre-flight again

`git switch -c feat/backend-slot-c` from `main`. Re-run PF1, PF3 and PF5 on the branch base (minutes):
anything that changed since 2026-11-27 changes the plan. `./oliva verify` green as the baseline.

## Step 1 — the state, the card, the birth

**What.** `backend=custom` read from `.oliva-app`; `./oliva init --backend=default|custom`; the card;
the scaffold; the refusals; the price.

- `scripts/oliva/lib.sh` and a **self-contained** `scripts/lib/backend-slot.sh` (the deploys do not
  source `lib.sh`: lesson of 1.12.0's `build_guard`): `oliva_backend_slot` → `default` (no marker,
  no line) or `custom`; any other value is an error that names it.
- `scripts/oliva/init.sh`: `--backend=custom` removes `backend/` and `docs/examples/*.php.example`,
  writes from `scripts/oliva/templates/backend-custom/`: `backend/Dockerfile` (one stage `app` that
  fails with "backend/Dockerfile is not filled yet…", aliases `prod`, `staging` (seed and probes go
  there), `dev`), `backend/CONTRACT.md`, `.env.backend` without FrankenPHP/Caddy variables, the marker
  line. `env init` under custom: no JWT pair, **the empty `secrets/jwt/` directory** (PF2, confirmed). Refuses `--demo`. `--adopt --backend=custom`: declares only (marker +
  card if missing), refuses when `backend/Dockerfile` still has `frankenphp_upstream`.
- The card: one section per clause, mandatory first, each with a `Status: pending|done` line and what
  the clause means in plain words; then the declarations (`Uses queues:`, `Publishes realtime:`,
  `Runs scheduled tasks:`, each `pending|yes|no`). Parser in `scripts/lib/backend-slot.sh`: strict
  (unknown status or a missing clause is an error naming the line), CRLF tolerated.
- The birth output: the price, as decided in QC3 (what becomes the app's, what Oliva still
  guarantees, which checks will SKIP, the next steps). Short, readable, no alarm.

**Proof.** A birth in a cut clone (PF3 recipe): files present, no `*.php`/`composer.*` outside
`scripts/`, `docker compose build backend` fails with the scaffold's message. Filling only `app`
(busybox control of QC3): `prod` without seed, `staging`/`dev` with it.
💥 `--demo --backend=custom`; `--backend=bogus`; `--adopt --backend=custom` on a default backend;
a card with `Status: finished`; a card deleted. Each refuses or errors, saying why.

## Step 2 — the slot rule in `sync.sh`

**What.** As specified in QC4 and its implementation notes: `slot-paths.txt`; `apply_slot_rule` after
`apply_identity_rule` on every merge; "moved out of a replaced slot"; drift ignores the slot; `locks`
skips composer **and does not print "composer: sin cambios" after the SKIP**; the "Oliva changed
dependencies" line leaves the slot out; the "merge completo" message names replaced slots;
`lint_upgrade_actions` accepts `slot: backend=default` (PF5) and rejects any other value; pending
actions with it are not counted in a custom app, the note still shown, marked "(default backend only)".

**Proof.** A test script `tests/sync-slot-rule.sh` (project path) rebuilding the QC4 harness: apps born
from `release` at a tag (cut clone for the branch), real `sync.sh start`. M1–M6 again, same results.
💥 add/add in `backend/`; a gitignored file in `backend/`; a default app (the rule must not fire: M4);
an upgrade note with `slot: backend=bogus` (lint red).

## Step 3 — bind mounts

**What.** Every bind mount of `docker-compose.override.yml`, `docker-compose.prod.yml`,
`docker-compose.staging.yml` (and shared-infra if any) in long syntax with
`bind: create_host_path: false`. `bind_guard` (spec: QC8 part 2) in a self-contained
`scripts/lib/`, called by `doctor`, `verify` (static, before `up`) and both deploys (before `down`).
`init --backend=custom` derives the clean override **from the current override by a deterministic
transform** (drop the backend-image services' mounts of PHP paths, `user:`, FrankenPHP/XDG variables;
keep `target: dev`), then adds the explanation comments. One source of truth: no second template to
drift. `sync.sh` says so when a merge touches those blocks in a custom app.

🔍 Compose 2.24+ is already required (`!override`); check `create_host_path` is honoured by the
oldest Compose the deploys accept.

**Proof.** B0–B16 again. PF1 again with the long syntax: fresh clone + `env init` + `up --wait`, dev
and prod. 💥 the transform must leave every non-backend service **identical** in `docker compose config`
(diff of the frontend, gateway, database blocks: empty); a custom app with Oliva's PHP override (B5);
Docker-made `config/` + `config/jwt/` (B11's lesson); `up` with a missing source fails before any
container starts.

## Step 4 — the image gate

**What.** `scripts/lib/image-gate.sh` (spec: QC5 measurements): for the image every enabled
backend-image service will run (one in prod and staging today; compute it, do not assume), the
resolved `command[0]` of each service exists and is executable (`docker create` + `docker cp` over
the image `PATH`), `oliva-seed` and the probes (step 7) absent from prod, `oliva-seed` present in
staging; liveness with the environment **as Compose resolves it** for that service (never the raw
files: G13), the service's resolved `entrypoint`/`command` (not the image's when they differ), on an
internal network, the app's own gateway image as probe, `Host: localhost`; then `docker stop -t 10`.
Messages name the cause seen (404, wrong content type, no answer, exited: logs), and the fix. Replaces
`backend_health_guard` in `verify` (after `prod-build`) and in both deploys (after `build`, before
`down`). Prints its duration on every run (the watch).

**Proof.** G1–G15 on the final code. 💥 in the shared-infra simulation, a default app whose prod image
lost `oliva-consume` (with `queues`): the deploy stops at the gate, **the old stack still serves**;
Ctrl-C mid-gate leaves nothing; an app overlay setting `command:` on `backend` that does not serve
`/health` must fail even though the image's `CMD` would pass.

## Step 5 — `env check`, declarations, card severities

**What.** QC5 (2)–(4) and the QC1 hybrid warning: Oliva's `backend` rows skipped under custom, one line
announcing it; the app's rows checked; `queue_guard`/`realtime_guard` read the declarations under
custom (the existing logic for the default untouched); card severities exactly as decided.

**Proof / 💥** a placeholder in the app's own manifest secret (error under custom); `Uses queues: yes`
with `queues` off (deploy aborts before `down`); `no` with it on (warning); `pending` (warning every
run); `GATEWAY_BACKEND_UPSTREAM` pointing elsewhere with the default `backend` in the stack (hybrid
warning), and not when it points at `backend`; the card deleted (verify red, deploy aborts).

## Step 6 — slot-aware `verify`, `doctor`, CI; `oliva-test`

**What.** QC6 as decided: SKIP format and summary; `health` and `mercure` from the gateway container
(key from `realtime`, URL the backend's resolved `MERCURE_URL`); `migrations` per backend; `tests`
replacing `phpunit` (`OLIVA_VERIFY_SKIP=phpunit` and `OLIVA_CI_SKIP` containing `phpunit` still
skip it); `oliva-test` in the default's dev and staging stages (`test-db` logic inside + PHPUnit);
`conformance.sh` writes `.oliva/conformance-state` (image id, date, verdict per K) and a `conformance`
step in `verify` reads it, custom only; `doctor` per QC6, UID via `/proc/<pid>` ("not measurable" off
Linux). `ci.yml`: a first step reads `.oliva-app`; PHP steps `if: default`; a `::notice` listing what
a custom run skipped; hadolint non-blocking for custom.

**Proof / 💥** a default app's `verify` output compared line by line with today's (only the gate added,
no new SKIP); a custom app's SKIP list equals the decided list; `OLIVA_VERIFY_SKIP=phpunit` still
skips; mercure step with a wrong key red; CI run on the branch (`workflow_dispatch`) green for the
default.

## Step 7 — probes D1 and D2

**What.** QC7: `oliva-probe client-ip` (the step-0 spike, as an Oliva file in `backend/frankenphp/`)
and `/_oliva/slow` (outside the repository's `public/`), copied only into the default's staging and
dev stages; conformance runs D1 (private peer → the header's address; public peer → the peer) and D2
(5 s request, SIGTERM at 1 s, the request completes) against `--staging`; "declared, not tested" when
absent; the two warnings (`public/index.php` calling `setTrustedProxies`; prod and staging
`ENTRYPOINT`/`CMD` differing).

**Proof / 💥** the spike's four rows again through conformance; D2-2 (a server that drops the request);
the probes copied into the prod stage (the gate fails); a `setTrustedProxies` line in a copy's
`public/index.php` (warning); a staging stage with another `CMD` (warning).

## Step 8 — the control backend and its CI job

**What.** `tests/custom-backend/` (added to `scripts/oliva/project-paths.txt`): Python, the whole
contract (see QC9), its filled card. CI job `custom-backend`: clone the checkout, cut the project
paths, `./oliva init x --backend=custom`, copy the fixture **from the original checkout** (PF3 ⚠),
build, `./oliva verify`, `./oliva conformance`.

**Proof / 💥** the fixture broken one clause at a time, as phase B's negative controls: each mandatory
clause makes the job red; the job red when the fixture is missing from the born app.

## Step 9 — the contract and the docs

`docs/oliva/backend-contract.md`: the price section (QC1, plain and clear), the custom flow, the new
recommended clauses (`oliva-test`, the probes), the seed with nothing to seed, what the overlays give
every backend-image service, the two probe limits, the image gate. `docs/oliva/agent-guide.md`,
the README template, `docs/roadmap.md`, `docs/oliva/UPGRADING.md` `## 1.13.0` with labelled actions
(`[merge]` the override in long syntax, naming an app's own mounts in that block; `[local, guard:
bind-mounts]`; **QC10: `[local]`/`[host]`, guard `queue`: an app using realtime adds `realtime-relay`
to `COMPOSE_PROFILES`**; `phpunit` → `tests` in `OLIVA_VERIFY_SKIP`/`OLIVA_CI_SKIP`, the old name still
accepted; `scripts/lib/test-db.sh` gone, inside `oliva-test`), the friction log (every service
receives the whole `.env`: QC8 (4)), and the agent guide's realtime section (two profiles).

## Step 10 — the proof, then the release

E1–E8 as in QC9, in order. Then every 💥 of steps 1–8 again on the final code. Then the phase-3 probe of
`E-unbundle-roles` re-run (Q5). **The gate watch:** fill the table below from every step and from E5;
review it with the maintainer **before** cutting. Then `UPGRADING.md`, the `agent-commits.md` entry
for phase C (ask the maintainer, as the protocol says), `release.sh 1.13.0`; the push is the
maintainer's call.

| Where | Image | Gate time | Result | Notes |
|---|---|---|---|---|
| step 4, dev machine (`verify`) | default prod, every profile | 2 s | PASS | 2026-11-27 |
| step 4, dev machine (test) | default prod, compose | 3 s | PASS | |
| step 4, simulation `deploy.sh` | default prod, `realtime` | 3 s | PASS | |
| step 4, simulation 💥 | default prod, `/health` renamed | 6 s | FAIL as it should, old stack kept serving | |
| step 4, simulation `deploy-staging.sh` | default staging | 1 s | PASS | |
| E1 `ci.sh` (`verify`) | custom prod (control backend) | 3 s | PASS | |
| E5 simulation | default prod | 3 s | PASS | `realtime,realtime-relay` |
| E5 simulation | default staging | 2 s | PASS | then seeded |
| E5 simulation | custom prod | 4 s | PASS | |
| E5 simulation | custom staging | 3 s | PASS | then seeded |
| E5 simulation 💥 | custom prod, `/health` renamed | 6 s | FAIL as it should, old stack kept serving | |
| E6 (`sync.sh verify`) | custom prod after a synthetic 1.13.1 | 3 s | PASS | |
| E8 copies | viri-engine / finanzas-ong / crypto-pulse | 3 s / 2 s / 3 s | PASS ×3 | one fong run failed for the right reason: `.env` with a public `JWT_PASSPHRASE` (my own test state), the image refused to start, the gate showed the refusal in 1 s |

**Reviewed with the maintainer, 2026-11-27: approved as it is for 1.13.0**; it stays under watch on the
first real deploys. Also decided before the cut: X26 (the `GATEWAY_*_UPSTREAM` knobs) is fixed in 1.13.0,
with its tests and 💥, and phase C gets its `agent-commits.md` entry with the release.

## Step 10b — X26: the gateway's upstream knobs (decided 2026-12-02)

X26 (friction log): `GATEWAY_{BACKEND,REALTIME,FRONTEND}_UPSTREAM`, documented in `.env.example`
since 1.9.0, never reach the gateway: it has no `env_file` (no secrets, on purpose) and no compose
file interpolates them. Measured again with a prototype on a scratch copy before deciding.

**What frames every decision below.** The deploys use a fixed list of `-f` files and the four
production overlays are Oliva's (`owned-paths.txt`); the only compose file an app edits is
`docker-compose.override.yml`, dev only. So in production the knob is the *only* way to replace a
slot, and it can only point **out of the stack**: an external host, an IP, or, on shared infra,
another project's alias on `proxy_net`. Running a service of the app's own *inside* the production
stack (what the Q5 probe did in dev) is a separate, larger gap: friction X27, not in 1.13.0.

The prototype (`${GATEWAY_*_UPSTREAM:-<default>}` in the base file, the dev frontend in the override)
works in all four stacks; an empty value falls back to the default (`:-`); a literal in a later
compose file wins over the knob; a shell export wins over `.env` (Compose's normal order).

### Decisions

| # | Problem | Decision |
|---|---|---|
| 1 | Staging interpolates the production `.env`: it would inherit an out-of-stack backend (staging on production's data, the incident the queues already had), hub or frontend | **Staging has its own knobs**, `STAGING_GATEWAY_{BACKEND,REALTIME,FRONTEND}_UPSTREAM`, interpolated in `docker-compose.staging.yml` with Oliva's defaults: safe by default, mirroring production is an explicit value. `.env.staging` cannot feed the gateway (it carries `DATABASE_URL`) |
| 2 | A knob that sat ignored in a `.env` starts to take effect on upgrade; the deploy would not notice a broken one (`up --wait` waits for the backend's own healthcheck, never through the gateway) | **C:** `env check` errors when an upstream goes nowhere (deploys stop before `down`): a bare name that is not a service of a standalone stack; `frontend:3000` outside dev, `frontend:80` in dev. On shared infra a bare name may be another project's alias: warned, not checked. A dotted host or an IP is announced as `REPLACED`. Values equal to the stack's default are silent. **B:** a `[host]` action in `UPGRADING.md` for the one-time transition (a knob that worked by mistake now routes traffic) |
| 3 | A knob in `.env` can still lose to a literal (an app's override, an extra `-f` in dev) or to a shell export | `env check` **warns** when the gateway resolves something else than the `.env` value, naming the cause (shell export, or an `environment:` entry). The point-1 announcement lives here too: on the staging stack (gateway image `-gateway:staging`), a `GATEWAY_*` knob with no `STAGING_` pair is announced ("staging routes X to <default>, production to Y"), and staging deliberately sharing production's out-of-stack backend or hub is announced on every run. Messages name the `STAGING_` variable on staging (the hybrid warning included) |
| 4 | Custom apps and existing forks | Nothing in the template: `init --backend=custom` copies Oliva's gateway block as it is, and custom apps are born with the fix. A 3-way merge of a real fork's override (base v1.10.0) takes the line cleanly; its one conflict exists without the fix (long-syntax mounts). **Also fixed:** `sync.sh`'s `override_notice` compares only the blocks of the backend-image services, so a gateway-only change no longer tells a custom app to check its backend. `BACKEND_IMAGE_SERVICES` moves to `scripts/lib/backend-slot.sh`, one list for `init.sh` and `sync.sh` |
| 5a | `realtime_guard` tells the reader to "point GATEWAY_REALTIME_UPSTREAM at" an external hub, but never reads that knob; `_rt_relay_without_hub` also refuses a relay without a local hub | **An external hub works:** an upstream for realtime that is not Oliva's counts as the hub (`REPLACED`, inferred like a backend outside the stack); both guards accept it and announce it on every run. `env check` then errors when `MERCURE_URL` still points at `realtime`, `localhost` or `backend` |
| 5b | Docs | `.env.example` (no env-specific value to uncomment, the `STAGING_` knobs, a final newline), a new section of `docs/oliva/agent-guide.md` (none of it mentioned the knobs), `UPGRADING.md`, `backend-contract.md`, `roadmap.md`, `friction-log.md` (X26 fixed, X27 new), `env.manifest` and compose comments, the `realtime_guard` text. Older epics and runbooks stay as they are (record) |
| 6a | `env check` parses an upstream as `${1%%:*}`: `https://api.example.com` gives `https` (a false error under C), `a:80 b:80` only `a`. Caddy accepts both (measured with `caddy adapt`: TLS to `:443`, load-balanced) | The parser strips the scheme and checks every upstream of the list |
| 6b | Caddy forwards the client's `Host` to the upstream; an external service routing by `Host` answers 404 | **Measure (L7) and document** as a limit in the agent guide; a per-slot option is later work (friction log). Not changed: the stack's own backend needs the real `Host` |

### Tests (each with its 💥: the protection removed in a copy, the test must go red)

- **`tests/gateway-upstreams.sh`** (static: `docker compose config`, `env check`, the guards, on apps cut
  like `release`): S1 every knob reaches the gateway in dev, prod, shared infra, staging · S2 the
  defaults per stack, empty = default · S3 staging takes `STAGING_*` only · S4 the parser · S5–S6 the
  rules of decision 2 · S7 the warnings of decision 3 · S8 the staging announcements · S9 the
  external hub of 5a, both slot states, and its `MERCURE_URL` error · S10 the `[host]` action passes
  `release.sh`'s lint and shows in `sync.sh pending`.
- **`tests/sync-slot-rule.sh`**, extended: a gateway-only change keeps `override_notice` quiet, a
  backend-block change still prints it.
- **`tests/gateway-upstreams-live.sh`** (containers; the shared-infra simulation of a scratch copy,
  never `~/oliva`): L1 dev and L2 standalone prod route `/` to a probe outside the stack · L3
  `deploy.sh` routes to another project's alias on `proxy_net` and prints `REPLACED` · L4
  `deploy-staging.sh` serves its own without `STAGING_*`, mirrors with it, announces · L5 a deploy
  with `frontend:3000` in a production `.env` stops before `down` while the old stack keeps serving ·
  L6 an external Mercure hub end to end: a demo update reaches a subscriber through the app's gateway
  · L7 the `Host` an upstream receives.
- **Regression, once, on the final code:** custom-guards, verify-slot, sync-slot-rule, init-custom,
  bind-mounts, probes, `custom-backend/ci.sh`, `negatives.sh`, `./oliva conformance` (its literal
  `echo:80` must still win), the `env-contract` CI job's commands, shellcheck, actionlint.
- **Only on a real host** (no VPS today; recorded for the first real deploy): an `https://` upstream to
  a public host with a valid certificate (TLS, SNI, the `Host` of 6b on a real hosting), real DNS of
  external hosts from the gateway, the infra edge with a real domain in front of `<app>-gateway`.

### Results

Implemented 2026-12-02 as decided. Everything below was run on this code; nothing was skipped.

| Suite | Result | Time | Notes |
|---|---|---|---|
| `tests/gateway-upstreams.sh` | 53/53 | 9 s | S1–S10 |
| `tests/gateway-upstreams-live.sh` | 21/21 | 1.5 min warm | L1–L7; cleanup verified empty |
| `tests/sync-slot-rule.sh` | all held | 22 s | S10 now changes a backend block; S11 new (gateway-only change: no notice) |
| blow-ups M1–M12 | 12/12 red | 2 min | each protection removed in a scratch copy: base interpolation, the override line, staging's own knobs, the parser, the Vite-port rule, standalone "goes nowhere", the knob-loses warning, the staging announcements, the realtime guards' external hub, the `MERCURE_URL` check, the narrowed override notice, the `[host]` action |

**Measured on the way.**
- **L7:** the upstream receives the client's `Host` (`localhost:18080`, or whatever the client
  sent), never its own name. Documented in the agent guide and `.env.example`; the per-slot option
  is friction X28.
- **L6:** a demo update dispatched by the app, delivered by its relay to a hub outside the stack,
  reached a subscriber connected through the app's gateway; no local hub ran. Without the knob the
  same deploy stops (`RELAY WITH NO HUB`), as before.
- **L5:** `frontend:3000` in a production `.env` stopped `deploy.sh` before `down`: same containers,
  same start times, the old stack kept answering.
- **L1 negative control:** the 1.12.1 compose files, same `.env` line, the probe not reached (X26 as
  it was).

**Test-harness defects found and fixed** (none in the product):
- `tests/custom-guards.sh` and `tests/init-custom.sh` defined a helper named `cut`, which shadowed
  coreutils `cut` inside the libraries they source: `oliva_is_public` there ran `git clone` and
  never matched, so those suites could not see a publicly known secret (none of their assertions
  depended on it). Renamed `cutapp`; the new suites use the same name.
- The live suite's first cleanup wrote `down … --profile '*'`; `--profile` is a global option and
  goes before the subcommand, so every `down` failed into `/dev/null` and left the stacks up. The
  next run refused to start (its guard against an existing `proxy_net`), which is how it surfaced.
  Fixed, and the cleanup now prints whatever it left behind.

**Only on a real host** (no VPS; for the first real deploy): an `https://` upstream to a public host
with a valid certificate, real DNS of external hosts from the gateway, the infra edge with a real
domain in front of `<app>-gateway`.

**Regression** (once, on the final code, 2026-12-02): custom-guards (37), init-custom, sync-slot-rule,
bind-mounts, the `env-contract` job's commands (dev and prod), `tests/custom-backend/ci.sh`,
verify-slot (5 min), `./oliva conformance` (CONFORMANT, D1 and D2 included), probes (9 min),
negatives (16 min, every break caught), actionlint: all green. One assertion had to change:
custom-guards' hybrid case pointed the backend at the bare name `elsewhere`, which decision 2 now
makes an error on a standalone stack (it goes nowhere); it points at `api.elsewhere.example` to keep
testing the hybrid warning, and the bare name is S6 of the new suite. Shellcheck (warning level):
nothing new in the product scripts.
