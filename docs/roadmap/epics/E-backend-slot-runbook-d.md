# Runbook — the backend slot, phase D (1.14.0): services of the app's own, in every stack

How to execute phase D of [`E-backend-slot.md`](E-backend-slot.md). Written for a session with no
memory of the planning, possibly run by a smaller model. Phase C's runbook
([`E-backend-slot-runbook-c.md`](E-backend-slot-runbook-c.md)) is the model for method and tone; its
step 10b (the gateway knobs, X26) is where this phase was found.

Markers: **⚠** a dangerous point · **🔍 re-check** an assumption to measure before acting ·
**💥** a deliberate break that MUST turn red; if it stays green, the step is not done.

**Phase D in one line:** an app gets one compose layer of its own (`compose.app.yml`), loaded last in
every stack (dev, prod, shared infra, staging) by every tool through one helper, checked by guards
before `down`; every slot's dev setup moves to a file of its own (`compose/<slot>/dev.yml`), so every
compose file has exactly one owner and any slot can later be replaced the same way.

**State (2026-12-05): phase D is closed**, steps 0–9 done; released as **1.14.0**. The step-by-step ledger was folded
into `agent-commits.md` ("[backend slot · phase D]"), the measurements of step 9 are M12b in the epic.

**State before the steps (2026-12-03):** step 0 is **done**: M1–M20 measured (results in the epic, "Phase D
measurements") and **OD1–OD11 decided with the maintainer** (the epic, "Decisions for phase D": the
reasons live there, this runbook only executes them). 1.13.2 (X33) is released. Steps 1–9 below were
rewritten after the decisions, and the rewrite found new risks (N1–N7, below) that the steps
carry. Branch to create: `feat/backend-slot-d`, from `main` (1.13.2 + the phase D docs). **Size:** two
or three sessions for steps 1–9.

**Read before starting:** the epic's "Decisions for phase D" (OD1–OD11, X35, X36), its measurements
M8, M9, M14, M16, M18, M19, M20, and `docs/friction-log.md` X27, X31, X34, X35, X36.

## Why this phase exists

**The gap (friction X27).** The deploys run a fixed list of compose files, all four of them Oliva's
(`owned-paths.txt`). The only compose file an app edits is `docker-compose.override.yml`, and it is
dev only. So an app **cannot run a service of its own in production**.

*The example that frames it:* an app renders receipts as PDFs through a renderer service
(`gotenberg/gotenberg`), which its backend calls at `http://pdf:3000`. In dev it adds `pdf:` to the
override and it works. In production `deploy.sh` never loads the override, `pdf` never starts, and
the first receipt fails. The ways out today are all bad: edit `docker-compose.prod.yml` (Oliva's: the
next sync overwrites it or conflicts), run it by hand as another project (no guard sees it, the
backend reaches it only through a shared network, not at all on a standalone host), or edit the
deploy scripts (Oliva's). Since 1.13.0 pointing a gateway knob at such a service at least fails
loudly ("goes nowhere"), but there is still no path.

**How apps change the stack today** (measured 2026-12-02):

| Kind | Mechanism today | Where |
|---|---|---|
| Replace | `backend=custom` (the app's code and Dockerfile in the slot); `DATABASE_URL`/`RABBITMQ_DSN` pointing outside; gateway knobs, out of the stack only | `.oliva-app`, `backend/`, `.env` |
| Leave out ("absent", later) | opt-in profiles (`queues`, `cron`, `realtime`, `realtime-relay`); an inert profile disables `database`/`rabbitmq` on shared infra. The backend cannot be absent yet | `COMPOSE_PROFILES` |
| Modify | variables (`.env`, `.env.backend`, `WORKER_CONSUME_ARGS`, ports, knobs), files Oliva reads (`gateway/app.d/*.caddy`, `php-extensions.txt`, the crontab), and **in dev only** the override | compose: dev only |

**What the apps actually do** with the override (each against the Oliva version it is on):
finanzas-ong adds a service (`mailpit`, dev only) **and modifies two of Oliva's** (`MAILER_DSN` on
`backend` and `scheduler`); viri-engine **modifies** `backend` (a bind mount of its test fixtures);
crypto-pulse changes nothing. These numbers do not size the design; they prove both needs exist.

**Precedent inside Oliva:** `gateway/app.d/` is the app's place inside an Oliva component (Oliva
owns the Caddyfile, the app adds snippets, `sync.sh` never treats them as drift). The app layer is
the same idea for the whole stack.

## Decisions taken before step 0 (do not reopen)

| # | Decision |
|---|---|
| QD1 | **`docker-compose.override.yml` becomes Oliva's** (owned, synced, never edited by an app). The app layer is the **only** compose place of an app, in every stack, dev included. Every compose file has one owner, which ends the override's merge conflicts on every sync |
| QD2 | **The layer adds services, and may modify Oliva's services, if the measurements (M3, M4) show no real problem.** If modifying through the layer adds real complexity or risk, the layer only adds services (the standard for that) and modifications keep today's mechanisms. Decided after step 0, with the measurements in hand |
| QD3 | **Measure everything before each design decision.** Step 0 is a measurement phase; its results are reviewed with the maintainer, point by point, before step 1 |
| QD4 | Phase D of this epic; release **1.14.0** (a feature: minor, by semver) |
| QD5 | **One helper builds every compose file list** (accepted 2026-12-02). Today the list is written by hand in 34 places of 11 files, plus implicit `docker compose` calls that rely on the default files: adding a layer by hand there guarantees a silent miss. A test fails on any compose file list outside the helper |
| QD6 | **The current apps may be changed as needed.** The best design for Oliva and future apps wins; moving the existing apps' changes to another file is accepted. The migration must exist, be loud (an upgrade action with a guard where state can be checked) and lose nothing |
| QD7 | **Nothing silent.** Whatever the layer adds or changes in Oliva's services is announced on every run, like every replacement in Oliva; whatever breaks isolation stops a deploy before `down` |

How step 0 refined them: QD1's "the override becomes Oliva's" became OD5 (Oliva's override disappears, each
slot's dev blocks in `compose/<slot>/dev.yml`; `compose.override.yml` is the app's, dev only); QD2 was settled by OD3
(modifications allowed through an allowlist).

## What was decided (summary; the epic has the reasons)

| # | Decided |
|---|---|
| OD1+OD2 | Files: `compose.yaml` (Oliva's entry: one `include` path list), `compose.base.yml` (was `docker-compose.yml`), `compose/<slot>/dev.yml` (OD5), `compose.app.yml` (the app's layer, every stack, empty is valid), `compose.override.yml` (the app's, dev only, discovered by Compose), `compose.prod.yml`, `compose.staging.yml`, `compose.shared-infra.yml`. No staging file |
| OD11 | Minimum Compose **2.26.0**; a version guard (`doctor`, `verify`, the deploys before `down`); CI on both ends; no ceiling |
| OD5 | Each slot's dev blocks in `compose/<slot>/dev.yml`: Oliva's in a default slot, the app's otherwise (slot rule). A slot's files touch only its own services (R2, tested). The service → slot map is data read from the ref (R3) |
| OD3 | On Oliva's services the layer may only: add the app's own variables, add volumes on new targets, `depends_on`, `labels` (each announced). Everything else refused (allowlist, R4). Isolation keys refused on every service. A writable bind of the checkout stops a staging deploy. The dev-only file relaxes the rules except isolation and `image:` on a building service |
| OD4 | A: a layer service that builds declares `image: ${COMPOSE_PROJECT_NAME}-<svc>:${OLIVA_STACK:-dev}`; the helper exports `OLIVA_STACK`. B: a restart policy requires a healthcheck; X31 fixed (Oliva's `frontend` gets one). C: `deps.sh audit` scans the layer's images. D/X34: pull before `down` |
| OD7 | `app_network` required; `data_net`/`proxy_net` refused in every form; project networks allowed without `name:`/`external`; reserved names (`postgres`, `rabbitmq`: data); a stated limit (no shared Postgres from a layer service on shared infra). X35: a check in 1.14.0, per-project networks later with the `oliva-shared-infra` kit |
| OD8 | Staging interpolates `--env-file .env --env-file .env.staging` (always both, in that order: M20); `COMPOSE_PROFILES` in `.env.staging` is staging's; an app variable `.env.staging` does not set stops the staging deploy; X36 fixed (staging's own secrets and key pair); `env_file` refused in `compose.app.yml` |
| OD6 | The override migration runs in **`./oliva init --adopt`** (its second job, stated in six places), from history, proven before writing, stopping and naming what it cannot place; guard `compose-layout` |
| OD9 | CI: file lists from `./oliva compose-files`, bake with no fixed targets, the smoke stack with the layer, a static `layer` step, a positive-control job `app-layer`, both Compose ends, hadolint non-blocking on the layer's Dockerfiles, Trivy report-only |
| OD10 | The layer block before `down`, a status line after `up`, `verify` step `layer`, a `doctor` line, `env check` per service with `share`, by value, `./secrets` binds, staging; X35 static before `down`; one implementation (`scripts/lib/layer-guard.sh`); no secret, hash or fragment ever printed |

## New risks found while rewriting the steps (N1–N7)

Found by reading the code against the decisions (2026-12-03). Each is carried by a step, with its own 💥.

| # | Risk | Evidence | Where it is handled |
|---|---|---|---|
| N1 | **The deploy that crosses to 1.14.0 is run by the previous `deploy.sh`.** It builds `COMPOSE=(… -f docker-compose.yml …)` (`deploy.sh:26`) and sources its libraries **before** `git pull` (`:38`); bash keeps executing the old file. After the pull `docker-compose.yml` no longer exists. And `env_check` returns **0** when `config` fails (`env-check.sh:212-214`, M4's "unresolvable stack" row): the old script's first guard waves it through. Whether it then stops before `down` (every compose command fails on the missing file) or somewhere worse is **not measured** | code read | step 2: 🔍 measure the crossing with 1.13.2's `deploy.sh` and `deploy-staging.sh` in the simulation; from 1.14.0 the deploys **re-exec themselves after the pull** when the script changed, so future crossings run the new code; the guards stop on an unresolvable stack instead of returning 0; the `## 1.14.0` note gives hosts a `[host]` action (`git pull`, then `SKIP_PULL=1 ./scripts/deploy.sh`) |
| N2 | **`-f` turns Compose's discovery off.** A helper that gives dev as `-f compose.yaml` does **not** load `compose.override.yml` (Compose discovers the override only without `-f`): `verify`'s and `doctor`'s dev view would differ from the developer's bare `docker compose up` | Compose's documented rule; M18 measured discovery bare only | step 1: 🔍 measure on both ends; the helper's dev list is `compose.yaml` plus `compose.override.yml` when present, and a test asserts a dev-only service appears in each tool's view and in a bare `up` |
| N3 | **The root build context.** Corrected in step 1: no image of Oliva's builds from the root (contexts are `./backend`, `./frontend`, `./gateway`, `./realtime`, `scripts/oliva`), so compose files never entered one. The real exposure is a **layer service built with `context: .`**: the root `.dockerignore` did not exclude `.env` nor `secrets/` | code read | step 1: the root `.dockerignore` excludes `.env`, `.env.*` (not the examples), `secrets/`, the compose files; tested in `tests/compose-layout.sh`; step 3 adds a live 💥 (a layer service built from `.`: no `.env` inside) |
| N4 | **CI's builds without `OLIVA_STACK`.** bake-action called with the helper's list but without the variable tags a layer image `:dev` in the prod build, the M6 collision inside one job | OD4-A + OD9-1 | step 7: `./oliva compose-files <stack> --github-output` writes the list, the targets **and** `OLIVA_STACK` as step outputs, passed per step (`env: OLIVA_STACK`); not `$GITHUB_ENV` (decided in step 7: exported, it reaches every later step, and a job building prod then dev tags dev's layer images `:prod`); 💥 a prod build in CI produces `<project>-<svc>:prod` |
| N5 | **Apps on 1.13.0/1.13.1 crossing straight to 1.14.0** run a `sync.sh` with X33: it dies after the merge, before the identity rule. And 1.13.x's `override_notice` (`sync.sh:150-162`) runs after the merge on a ref where `docker-compose.override.yml` no longer exists | code read, X33 | step 9: the real path from **1.13.1** too, not only from the apps' versions; `## 1.14.0` points such apps at `## 1.13.2`'s action |
| N6 | **X35's check must know who may own a name.** Infra's own `postgres`/`rabbitmq` sit on `data_net` legitimately; a non-Compose container (`docker run`) has no project label | OD10-6 | step 6: the allowed owners (infra's project) are data; a name owned by a container with no project label counts as another owner; part of the X35 verification the maintainer asked for |
| N7 | **git pairs the old override with `compose/backend/dev.yml`** (found in step 1: `git status` shows `docker-compose.override.yml -> compose/backend/dev.yml` as a rename). In a default app with edits (finanzas-ong, viri-engine) the merge can carry them silently into the backend slot's file, an Oliva file (M9's carry, now on the final name). In a custom app the slot rule restores `compose/backend/` to its pre-merge state, where the file did not exist: **it deletes it**, and `compose.yaml`'s `include` fails on the missing file | `git status` of step 1 | step 5: `init --adopt` reads the app's override from history and writes the dev-only edits to `compose.override.yml` (default) or the backend-image blocks to `compose/backend/dev.yml` (custom); `compose-layout` red on a slot file that differs from Oliva's (default) or is missing (any); both cases on copies, the custom one included |
| N8 | **git's pairing of the old override is not stable** (found in step 5, real path: copies of the three apps synced to a test 1.14.0 cut like `release`). Step 1 saw a rename to `compose/backend/dev.yml`; this time finanzas-ong and viri-engine get a `modify/delete` conflict on `docker-compose.override.yml`, crypto-pulse a clean delete, and viri's `docker-compose.yml` is paired with `compose.base.yml` | step 5, measured | the migration reads history only (OD6-3), never what git did; tested with each resolution (keep, delete, combine) |
| N9 | **The sync's advice for that conflict leads to the hidden fifth file.** Both 1.10.0's and 1.14.0's `sync.sh` print `[MANUAL] docker-compose.override.yml → combinar: mantener lo del fork…`; a file kept next to `compose.yaml` is loaded **silently** by a bare `docker compose` (probe: service `stale` present, 0 warnings) and never by the tools (`-f`) | step 5, measured | 1.14.0's `sync.sh` labels the old layout's files `[LAYOUT]` (delete; `init --adopt` carries your edits from history); `compose-layout` red while one remains (OD6-7); the `## 1.14.0` action says it for apps whose old script runs the merge |
| N10 | **A clean crossing leaves nothing to detect.** After crypto-pulse's clean delete, or finanzas-ong's conflict resolved by deleting the file, the tree is on the new layout with no leftover: `mailpit` would be gone with every check green | step 5, reasoning on N8 | `.oliva-app` records the adopted layout (`compose_layout=1.14.0`, written by `init` at birth and by `init --adopt`); `compose-layout` red without it. Not read as a slot (only `slot-services.txt` names are) |
| N11 | **Tags cannot locate Oliva at the app's version**: viri-engine has none after v1.5.1 (release tags are on `release`, fetched without `--tags`). A merge base taken against the crossing merge's second parent is the app itself when `main` merged the sync branch: an **empty** diff, everything dropped, proof green | step 5, measured + reasoning | the base is `merge-base(<pre>, oliva-upstream/release or /main)`, must differ from `<pre>`, and its `OLIVA_VERSION` must equal `<pre>`'s; otherwise stop, naming the fetch |
| N12 | **The 1.5.1 apps cross with 1.14.0's `sync.sh`** (1.7.0's action takes the tooling first) **and are not adopted yet** (no `.oliva-app`); viri-engine is, and today `init --adopt` on an adopted app dies "already initialized" (rc 1) | step 5, measured | one `init --adopt` does what is missing: the 1.7.0 identity and the layout; on an app already on the layout: "nothing to adopt", rc 0 |
| N13 | **`compose.app.yml` is not an identity path**: a change to Oliva's empty template would conflict with every app's layer | step 5, reading | added to `identity_paths` (absent before the merge: the rule leaves Oliva's, so the crossing is unaffected) |
| N14 | **"Oliva's own repository" was `docs/roadmap.md` without `.oliva-app`**: an app synced from `main` before 1.7.0 still carries `docs/roadmap.md` until the crossing deletes it (measured: deleted when unmodified), so an app that kept an edited roadmap would pass the guard as Oliva, with no marker and no checksums; and `init --adopt` in Oliva's repository stopped on a misleading "squashed merge?" | step 5, measured + reading | the test is `docs/friction-log.md` (on Oliva's `main` only: absent from v1.5.1 and from every release, measured); `--adopt` refuses there by name |
| N15 | **The identity half of `--adopt` committed every untracked file** (`git add -A`, since 1.7.0): a stray notes or credentials file in the checkout went into the adoption commit | step 5, reading, then measured | files untracked before the run are left out of the commit (a note file stays untracked, measured) |
| N16 | **A refused final commit (a hook) left the result staged with only git's message**, and nothing said how to finish or undo | step 5, attack | `init` says the result is staged, the command to commit it, and `git reset --hard HEAD` to undo (the tree was clean before; untracked files stay) |
| N17 | **The helper's advice without `compose.base.yml` was `init --adopt`**, which stops there ("sync first"): it happens when the tools are newer than the compose files (the 1.7.0 action takes the tooling before the merge) | step 5, reading | the message says to merge Oliva first, then `init --adopt` |

**Still unmeasured, carried as 🔍 into the steps:** `env_file` inlining in `config` across versions (step 3: the
rule reads text, so only its test needs it); bake-action on the runner's buildx 0.39.1 with the helper's list (step 7,
the branch's CI run); `COMPOSE_ENV_FILES` as the fallback of `--env-file` (not needed unless M20 changes); a cold build
and `doctor` with the stack up (M12's gaps: step 9 measures them with the final code).

## Method (every step)

1. One commit per step on `feat/backend-slot-d`, its proof in the message. A step is done when its proof and **every
   💥 of the step** ran: each 💥 alone, restored after. A 💥 that stays green is a bug in the step.
2. **Never touch the real apps.** Throwaway copies under the session's scratch directory, **named differently from the
   app** (X25). Deploy tests use the shared-infra simulation (phase C's runbook, "The shared-infra simulation";
   **⚠ `deploy.sh` deletes `*.md` and `docs/` of the checkout it runs in: never in `~/oliva`**).
3. Shared infra is Oliva's (the maintainer, 2026-12-03: the future `oliva-shared-infra` kit): `~/infra` may be changed
   when a step needs it, in its own commits there. Phase D does not need it (X35's real fix is later).
4. Test helpers are never named after a system command (`cut`, `head`…): they shadow it inside the libraries a suite
   sources (gotcha 49).
5. Every new guard: **(a)** acts where the agent acts (`doctor`, `verify`, the deploys before `down`); **(b)** names the
   fix; **(c)** costs nothing when it does not apply (an app with no layer: silent); **(d)** fails on what it cannot
   read instead of passing (N1: a guard that returns 0 on an unresolvable stack is a bug).
6. Static probes run on 2.26.0 here and on the runner's Compose; any behaviour a step relies on that is not in
   `tests/compose-semantics-probe.sh` is added there first.
7. After the last step, **the whole battery once on the final code**, and a CI run on the branch (`workflow_dispatch`)
   before the release.

## Sensitive points: where something can fail silently, and what makes it blow up

| Point | Silent failure it could hide | 💥 that must turn red | Step |
|---|---|---|---|
| The helper | a script still writing its own list: the layer missing in that one stack | a `-f compose…`/`-f docker-compose…` outside the helper fails the drift test; the helper dropping the layer from one stack fails that stack's tests | 1 |
| Base first (M18) | a list starting with a slot file: paths resolve against `compose/<slot>/`, silently in `config` | a list built with a slot file first: the helper's test red | 1 |
| Dev discovery (N2) | `verify`/`doctor` blind to `compose.override.yml` | a dev-only service: present in a bare `up`, in `verify`'s dev stack and in `doctor` | 1 |
| Subdirectory (M13) | a bare `docker compose` from `backend/` without the layer | a layer service running after `docker compose up` run from `backend/` | 2 |
| Compose version (OD11) | a host on 2.24 resolving differently | Compose 2.25 (downloaded): `doctor`, `verify` red, a deploy aborted before `down`, naming version, minimum, fix | 1 |
| Build contexts (N3) | the layer's file baked into an image | `find /` in each built image: no compose file | 1 |
| The crossing deploy (N1) | the old `deploy.sh` passing its guards on a tree it cannot resolve | 1.13.2's `deploy.sh` across the pull in the simulation: stops before `down`, the stack serving; 1.14.0's deploys re-exec after a pull that changed them | 2 |
| Unresolvable stack (M4) | every guard returning 0 on a stack Compose cannot resolve | broken YAML in the layer, `profiles: [never]` on `backend`: the first guard stops, naming the file, before any build | 2 |
| Pull after `down` (X34) | a registry failure after the stack stopped | an unpullable image in the layer: abort before `down`, the stack serving | 2 |
| Staging interpolation (M20) | one `--env-file` replacing `.env`: production's variables unset | the helper's staging call without one of the two files: its test red | 2 |
| Orphans | a service removed from the layer still running | remove a layer service, deploy: gone (`down --remove-orphans` with the new list) | 2 |
| `down` scripts | a profile-gated layer service surviving | a profiled layer service: gone after `down*.sh` | 2 |
| Allowlist (OD3, R4) | a key Compose adds later passing through | an unknown key on an Oliva service: refused | 3 |
| Isolation | `container_name`, `name:`, `network_mode`, a fixed tag reaching another app | each alone in the layer, and in the dev-only file: stops before `down` | 3 |
| Networks (OD7) | a layer service on `data_net`/`proxy_net`, or without `app_network` | each: refused before `down`; a reserved name (`postgres`): refused | 3 |
| Dev value in production (M5) | `MAILER_DSN: smtp://mailpit` in the all-stacks layer | announced as a modification of `backend` in production, naming the key | 3 |
| Images (OD4-A) | dev and prod builds sharing a tag; a host-wide tag renamed | a building service without the exact `image:` form, or with `image: alpine:3.20`: refused | 3 |
| Healthcheck (OD4-B, M11) | a crash-looping service reported `Healthy` | a restart policy with no healthcheck: refused; a disabled image healthcheck: refused; X31: a test that every long-running Oliva service has one | 3 |
| Writable bind (OD3) | production and staging writing one directory | `./data:/data` in `compose.app.yml`: the staging deploy stops | 3 |
| `env_file` (OD8-E) | production's values in staging; every secret in a service | `env_file` in `compose.app.yml`: refused (read from the text) | 3 |
| Slot files (R2) | a slot's file editing another slot's service | a block of `gateway` in `compose/backend/dev.yml`: the invariant test red | 4 |
| Custom dev blocks (M10) | the default's PHP mounts on a custom app's services | a born custom app's dev `config`: no PHP mount on any of the five services | 4 |
| Map as data (R3) | an old `sync.sh` deciding by code that no longer matches | the map read from the ref by a 1.13.2 `sync.sh` in the test | 4 |
| Migration (OD6) | an override edit lost or sent to production | the three apps' copies: each edit in `compose.override.yml`, none in `compose.app.yml`; a removal / variable / forbidden key: stop naming it, nothing written | 5 |
| Old layout left (M17) | a `docker-compose.override.yml` still loaded silently | either old file present: `compose-layout` red in `doctor`, `verify`, the deploys | 5 |
| Silent carry (M9) | an edit carried into an Oliva file by git's rename detection | an Oliva compose file differing from its version: `compose-layout` red | 5 |
| Secrets per service (M16) | a layer service on a placeholder; a false red from the backend's copy | both M16 cases flipped | 6 |
| Oliva secret in a layer service | the key under another name; the JWT pair as a file | `PDF_KEY: "${JWT_PASSPHRASE}"`, a `./secrets/jwt` bind: red; with `share`: announced; output grepped: no secret value anywhere | 6 |
| Staging secrets (X36) | staging signing tokens production accepts | a staging secret equal to production's: red; the two stacks' resolved key mounts differ | 6 |
| Staging inheritance (OD8-C) | a third-party key of production used by staging | an app variable unset in `.env.staging`: staging deploy stops naming it | 6 |
| X35 | another project's container answering one of this project's names | every case of step 6's verification | 6 |
| CI | the layer never built or started in CI; a prod build tagged `:dev` (N4) | job `app-layer` green on a working layer, red on a crash-looping one; tags checked | 7 |
| Printed commands | docs or messages listing compose files by hand | the grep test: no hand-written list in docs, messages, templates | 8 |
| `init --adopt` (OD6) | its second job undocumented somewhere | the six places grepped by a test | 8 |
| The three apps (N5) | 1.14.0 breaking one on sync | copies synced by the real path, from their versions and from 1.13.1 | 9 |

## Step 0 — measurements (done)

M1–M20 are in the epic, "Phase D measurements"; the probes are kept: `tests/compose-semantics-probe.sh`
(M2, M3, M5, M13, M17, M18, M20: static, re-run on any Compose in question), `tests/phase-d/` (prototypes and
probes of M9, M14, M15, M19). Not re-run unless a step changes what they measured.

## Steps

**Step 1 — the rename, the slot files and the helper (no layer yet).**
- Rename: `docker-compose.yml` → `compose.base.yml`; the three overlays → `compose.prod.yml`, `compose.staging.yml`,
  `compose.shared-infra.yml`; today's override split into `compose/<slot>/dev.yml` (backend, database, queue,
  realtime, gateway, frontend: one per slot that has dev blocks); `compose.yaml` with the `include` path list (base
  first, the slot files, `compose.app.yml` last); `compose.app.yml` created empty with its explanatory comment.
- The helper: `oliva_compose_files <stack>` (`dev`, `prod`, `shared`, `staging`) in `scripts/lib/compose-files.sh`,
  self-contained; base always first; exports `OLIVA_STACK`; staging adds `--env-file .env --env-file .env.staging`
  (both, that order). Dev (N2): `compose.yaml` plus `compose.override.yml` when present. `./oliva compose-files
  <stack>` prints it (and `--github-output`, step 7). Every explicit list and implicit call of M1 goes through it;
  the conformance harness stays hermetic, commented.
- The version guard (OD11). `.dockerignore` patterns (N3). `owned-paths.txt`, `slot-paths.txt` (`backend
  compose/backend/`), the service → slot map as data (R3).
- 🔍 first: N2 on 2.26.0 and the runner (added to the probe).
- Proof: for an app with no layer, each stack's resolved `config` equals 1.13.2's (only what the rename must
  change differs, listed in the commit); every suite green.
- 💥 drift test; base-first test; dev-only service in every tool's view (N2); Compose 2.25; a compose file inside
  an image (N3).

**Step 2 — the layer in every stack, and the deploys.**
- `compose.app.yml` in every stack through the helper. The deploys: pull before `down` (X34:
  `pull --policy missing --ignore-buildable`); **re-exec after the pull** when the script changed (N1); every guard
  fails on an unresolvable stack (method 5d).
- 🔍 first (N1): 1.13.2's `deploy.sh` and `deploy-staging.sh` crossing to this branch in the simulation: what they do,
  where they stop, whether the stack keeps serving. The `[host]` action of `## 1.14.0` is written from the result.
- Proof: a layer service called by the backend runs in dev (bare `up`, and from `backend/`), in `verify`'s stacks, in
  a real `deploy.sh` (standalone and shared) and `deploy-staging.sh`; staging resolves staging's values (M20); an
  app with no layer unchanged.
- 💥 the crossing (N1); an unresolvable layer; an unpullable image; a removed layer service (orphan); a profiled
  layer service after `down*.sh`; one `--env-file` only.

**Step 3 — the layer's rules (`scripts/lib/layer-guard.sh`).**
- OD3 (keys: allowlist; variables: only those of the app's `env.manifest`, amended 2026-12-03 in the epic), OD4-A/B, OD7 (including reserved
  names), OD8-E, the writable-bind rule; the dev-only file's relaxed rules. Text rules (`env_file`, exact `image:`)
  read the files; the rest the resolved `config`; the healthcheck rule after build and pull. X31: Oliva's
  `frontend` healthcheck, and the invariant test. The report of OD10 1–4.
- 🔍 the `env_file` inlining cases from the handoff, in the probe.
- Proof: M4's and M14's cases each caught or announced as decided; the M14 clean layer prints the reviewed block;
  an empty layer prints nothing.
- 💥 every refused key alone (in `compose.app.yml` and in `compose.override.yml`), each stopping a deploy with the
  old stack serving; each announcement removed turns its test red; an unknown key (R4).

**Step 4 — slot ownership.**
- R2 invariant test; `init --backend=custom` writes `compose/backend/dev.yml` from its template (no longer the
  override); `sync.sh`'s `override_notice` replaced by the slot rule on `compose/backend/`; the map read from the ref.
- Proof: a born default app and a born custom app resolve the same dev `config` as 1.13.2 (custom: no PHP mounts on
  the five services); a sync of an untouched app is silent; a 1.13.2 `sync.sh` honours the new slot line from the ref.
- 💥 a slot file touching another slot's service; the default's dev file in a custom app; an app's edit to an owned
  slot file: drift named.

**Step 5 — the migration (`init --adopt`, guard `compose-layout`).**
- Per OD6 1–7. The `[merge, guard: compose-layout]` action in `## 1.14.0`.
- Proof: copies of the three apps synced to the branch **with their own old `sync.sh`**, then `init --adopt`: the
  proof (M15) holds, edits in `compose.override.yml`, `compose.app.yml` empty, `verify` green; `init --adopt` again:
  "nothing to adopt", rc 0.
- 💥 a removal, a variable in a modification, a forbidden key, a broken anchor, `COMPOSE_FILE` in `.env`: each stops,
  named, nothing written; an old file left; a silent carry (viri-engine's M9 case).

**Step 6 — environment: per-service secrets, `share`, staging's own secrets (X36), X35.**
- `env check` per OD10-5; the `share` KIND in the manifest parser (both manifests' header documents it); `env init`
  writes staging's secrets into `.env.staging` and its key pair into `secrets/jwt-staging`, mounted by
  `compose.staging.yml`; the `[host, guard: env]` action. X35's static check per OD10-6 with the allowed owners as
  data (N6). **Fail closed on production's config** (found in step 2): `deploy-staging.sh` skips
  `queue_guard_staging` when production's `config` does not resolve (`PROD_CONFIG=""`); the staging-vs-production
  checks of this step (equal secrets, inherited variables, vhost) must stop the staging deploy instead.
- Proof: M16's table flipped; staging and production resolve different secrets and key mounts; a login token from
  staging rejected by production (live, the simulation).
- 💥 every row of the sensitive table for step 6; **every output of the step grepped for each secret's value and any
  substring of 8+ characters: none** (the maintainer: nothing of a secret is printed).
- **X35's verification (the maintainer's request):** in the simulation, with real projects: the shared network sorting
  before and after the app network; another app's `backend`, a layer-named service, a `docker run` container with the
  name, infra's own `postgres` (allowed), a pre-1.9.0 frontend alias on `proxy_net`, production and its staging. Each
  red or green as it should; any case the static check cannot see is written down with what covers it.

**Step 6 — decisions and plan (with the maintainer, 2026-12-04, after reading the code).** Decisions:
- **S1 `env init` and staging:** staging is touched only where `.env.staging` exists; `./oliva env init --staging`
  creates it from `.env.staging.example`. The maintainer asked for **checks around this**, so that skipping it can
  never fail silently: see C1–C9.
- **S2 the app's `gen:` secrets** get a staging value of their own too (else OD8-C stops the deploy and the app
  copies production's, which X36 forbids). `-` and `plain` rows: "needs a value in .env.staging", never copied.
- **S3 by value: equal, or contained when the secret has 16+ characters** (refines OD10-5: a hand-built
  `postgresql://u:${POSTGRES_PASSWORD}@…` is not equal to anything). Only healthy values are compared (missing,
  placeholder, publicly known: not secrets). **Repeated values** are a case of their own: `MERCURE_JWT_SECRET` equals
  `MERCURE_PUBLISHER_JWT_KEY` by design (`same:`), and a derived value contains its sources. Rule: a `share` covers
  every Oliva secret whose value equals, or is contained in, the shared variable's value, and **says which**
  ("sharing MERCURE_JWT_SECRET also gives MERCURE_PUBLISHER_JWT_KEY: same value"); a message names every secret a
  value matches. The value is searched in the **whole resolved block** of the service (environment, command,
  entrypoint, labels, healthcheck, build args), not only `environment`.
- **S4** a service of `compose.override.yml` (dev only) receiving an Oliva secret: announced (`!`), not an error; in
  `compose.app.yml`: error. Oliva's `frontend`, `gateway` and `realtime` (except its own key) get the value check too.
- **S5 X35's allowed owner** of `postgres`/`rabbitmq` on `data_net`: the Compose project `infra` (data, in
  `layer-data.txt`; a host overrides it with `OLIVA_INFRA_PROJECT` in `.env`). Two owners of one name: red, always.
  A container with no project label is another owner (N6), so the simulation runs its `postgres` as project `infra`.

Found reading the code (not in the step's text): `env_check` opens the JWT key at a fixed path (`secrets/jwt`) with
the resolved passphrase: in staging that is a false red → the key directory is read from the resolved mount of
`/app/config/jwt`. `_fix`/`FILEV` read `.env` only: in staging a value correctly coming from `.env.staging` would be
reported as "overridden" → the stack's env files. `env.sh init` is wired to `.env` and `secrets/jwt` → parametrized.
The parser refuses an unknown KIND and a NAME that is a path (`secrets/jwt … share`) → both accepted for `share`;
`env init` skips `share` rows; a `share` row never widens `layer-guard`'s allowlist. A custom backend needs
`secrets/jwt-staging` created empty (`create_host_path: false`). Staging's mount goes on the four services that mount
the pair (`migrate` has none).

Checks around S1 (C1–C9), each with its 💥:
- **C1** the staging stack's `env check` without `.env.staging`: an error naming `./oliva env init --staging` (today
  Compose's own "file not found").
- **C2** each Oliva secret of staging (backend, realtime rows; the app's `gen:` rows) **absent** from `.env.staging`
  (it would inherit production's), equal to production's, missing, a placeholder or public: error → `env init`.
- **C3** `secrets/jwt-staging` missing; staging's passphrase not opening it; **the same key pair as production's**
  (public keys compared: not secret, never printed): error.
- **C4** in the staging `config`, every service that mounts `/app/config/jwt` mounts `secrets/jwt-staging`; one still
  on `secrets/jwt` (a layer or an edited overlay): error.
- **C5** staging's `DATABASE_URL` resolving to production's host and database: error (staging on production's data;
  the vhost has its check, the database had none).
- **C6** OD8-C: an app variable (app manifest, or interpolated by `compose.app.yml`) that `.env.staging` does not
  set: error naming it.
- **C7** `env init` treats a staging secret **equal to production's** as unhealthy and replaces it (the host path of
  X36: today's `.env.staging` inherits); idempotent otherwise (a healthy value is never rewritten); backup in
  `.oliva/env.staging.backup`; the passphrase change re-encrypts `secrets/jwt-staging` (same pair).
- **C8** `env init` says what it did with staging on every run (`staging: not set up here (.env.staging absent)` or
  the list); `.env.staging` mode 600 and git-ignored (`git check-ignore`), or error.
- **C9** `doctor` and `verify` run the staging check when `.env.staging` exists (today only the deploy does); a host
  whose Docker has a `<app>-staging` project and no `.env.staging`: `doctor` says so.
- **Fail closed:** `deploy-staging.sh` stops when production's `config` does not resolve (C2, C5 and the vhost check
  need it).

X35 (OD10-6, S5): from `docker inspect` of the containers on each shared network a service of this stack joins
(`DNSNames`, `Aliases`, the project label), the names this stack resolves (hosts of `DATABASE_URL`, `RABBITMQ_DSN`,
`MERCURE_URL`, the gateway's upstreams, the layer's services): a name of this stack's own registered there by another
owner, or an infra name with an owner other than the allowed one or with two owners → red. An engine without
`DNSNames` (Docker < 25): red, never "passed". `doctor`, `verify` (shared and staging stacks, when the shared networks
exist on this host), the deploys before `down`.

Tests for S3 (the maintainer: "check that every case works, repeated values included"): equality and containment
each alone; a secret under 16 characters contained in a longer value (silent) and equal (red); a layer value
contained in a secret (silent); `same:` pair with one shared (covered, announced) and with none (red, both named);
`DATABASE_URL` shared (its password covered) and only `POSTGRES_PASSWORD` shared while the service gets
`DATABASE_URL` (red); two unrelated secrets set to one value by hand (both named); a secret in `command`, a label, a
healthcheck, a build arg; quotes and `$$`; placeholder, public and empty secrets (never matched); `env_file: .env` in
the dev-only file (announced); output grepped for every secret value and every 8-character substring of one.

**Step 7 — CI and the audit.**
- OD9 1–9; `./oliva compose-files --github-output` (N4); OD4-C in `deps.sh scan-images`/`audit`.
- Proof: the branch's `workflow_dispatch` run green, `app-layer` exercising a real layer, both Compose ends.
- 💥 a crash-looping layer service in `app-layer`: red; a prod build's tags (N4); the job in an app: notice, no failure.

**Step 8 — docs.**
- `docs/oliva/agent-guide.md` (a section on the app's layer: what goes where, what is refused and why, dev-only,
  staging, images, `share`, the PDF renderer example; every old file name replaced), `backend-contract.md` (custom
  dev blocks), `actualizaciones.md`, `qa-y-staging.md`, `UPGRADING.md` `## 1.14.0` (labelled actions: `[merge, guard:
  compose-layout]`, `[host, guard: env]`, the crossing's `[host]` (N1), the 1.13.0/1.13.1 note (N5)), `README.md`,
  `docs/roadmap.md`, friction log (X27, X31, X34, X36 fixed; X35 partly), every `init` template explaining itself.
- **`init --adopt`'s second job stated in the six places** (OD6): `init.sh`'s usage header and `./oliva help`, the
  guide's sync flow, `actualizaciones.md`, `## 1.14.0`, the `compose-layout` message, `sync.sh start`'s closing lines.
- 💥 the printed-commands grep; the six-places grep.

**Step 9 — the proof and the release.**
- Suites: `tests/app-layer.sh` (static: every stack, every rule, the drift test), `tests/app-layer-live.sh` (the
  simulation: the PDF-renderer-like service in dev, standalone, shared, staging; breaks stopping before `down`),
  the sync and migration cases.
- The three apps' copies **by the real path** (their own `sync.sh`, `init --adopt`, `verify`), plus a copy at
  **1.13.1** crossing directly (N5). Never a hand migration: a failure of the real path is a bug in Oliva.
- M12's gaps with the final code (a cold build, `doctor` with the stack up).
- The whole battery once on the final code; the branch's CI run; `UPGRADING.md` dated; the audit; the
  `agent-commits.md` entry; `release.sh 1.14.0`. The push is the maintainer's call.

**Only on a real host** (no VPS today; recorded for the first real deploy): a layer service with real traffic
behind the shared edge; its image pulled from a registry; X35's check on a host with several real apps.

## Results

**N1, measured (step 2, 2026-12-03, the shared-infra simulation, Compose 2.26.0):** a bare origin and a host
clone; `deploy.sh` of `main` (1.13.2's code): rc 0, `/health` ok. Origin moved to step 1's commit; the host's
**1.13.2 `deploy.sh`, with its pull**: the pull succeeds (the deleted `*.md`/`docs/` of the previous deploy do not
block it); `env check` prints "could not resolve the configuration … not checked" and lets it through (the hole);
the docs cleanup runs; **the build fails on the missing `docker-compose.yml` and the deploy aborts before `down`**
("Nothing was stopped"); `/health` still ok, the previous containers untouched. Then `SKIP_PULL=1
./scripts/deploy.sh` (the new script): rc 0, `/health` ok. **The harmless outcome**: no outage; the price is a
misleading message ("the build failed"). So the `## 1.14.0` note carries a `[host]` action (after the pull, or
after a deploy that says the build failed: `SKIP_PULL=1 ./scripts/deploy.sh`, same for staging), and 1.14.0's
deploys re-exec after a pull that moved HEAD (future crossings run the new code) and stop on an unresolvable
stack at `env check` (the hole closed). Script: the session's scratch `n1/n1.sh` (not kept: the live suite of
step 9 carries the case).
