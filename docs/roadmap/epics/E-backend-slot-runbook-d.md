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

**State (2026-12-03):** step 0 is **done**: M1–M20 measured (results in the epic, "Phase D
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

## Ledger for the phase's `agent-commits.md` entry

Decided: phase D gets **one** entry in `agent-commits.md`, written in the commit that closes the phase. Each step adds
its line here as it lands, so nothing is reconstructed from memory at the end. The entry must list every file
(`git diff --stat <main at the branch point>..<closing commit>`), answer *why*, and name explicitly what was found
during execution and not foreseen by the plan. This section is deleted (folded into the entry) at the close.

**Step 1** (`700e2da`): the compose layout and the one helper, no layer behaviour yet.
- What: `docker-compose*.yml` renamed to `compose.{base,prod,staging,shared-infra}.yml`; dev split into
  `compose/<slot>/dev.yml`, loaded by `compose.yaml` (one `include` list: base, six slot files, `compose.app.yml`
  last); `compose.app.yml` (the app's layer, every stack) and `compose.override.yml` (the app's dev-only file);
  `scripts/lib/compose-files.sh` (`oliva_compose <stack>`, the only place a file list is built; `OLIVA_STACK`
  inside the command, never exported; staging with `--env-file .env --env-file .env.staging`; Compose >= 2.26.0
  guard; refuses a pre-1.14.0 checkout naming `./oliva init --adopt`); `slot-services.txt` (R3 map) read by
  `backend-slot.sh`; ownership lists; root `.dockerignore` (a layer service built from `.` would take `.env` and
  `secrets/`); every caller (deploys, downs, verify, `oliva`, env, deps, init) through the helper; conformance
  stays hermetic (`# oliva-compose-list: hermetic`); CI steps take the list from `./oliva compose-files`.
- Why: OD1/OD2 (b′/b″), OD11, M18–M20. One helper so no stack definition can drift (drift test in
  `tests/compose-layout.sh`).
- Proven: prod, shared and staging `config` byte-identical to 1.13.2; bare `docker compose` = the helper's dev
  view; suites green (compose-layout, verify-slot, sync-slot-rule, bind-mounts, custom-guards, gateway-upstreams,
  gateway-upstreams-live, init-custom, image-gate, probes, deps-base-images). Only diff in dev: the top-level
  `x-backend-build` (include does not propagate `x-*`; nothing reads it).
- Found during execution: an exported `OLIVA_STACK` clobbers between two stacks (moved into the command);
  rendering a template to `/dev/stdout` truncated the custom dev file (O_TRUNC; 17 failures; temp file + concat);
  sourcing `backend-slot.sh` without `slot-services.txt` killed `sync.sh` with rc 2 and no output (the function
  never fails now; 💥 red on the old code); N3 overstated (no Oliva image builds from the root: the risk is a
  layer service, hence `.dockerignore`); **N7** (git pairs the old override with `compose/backend/dev.yml` as a
  rename: edits carried silently into an Oliva file in default apps, file deleted by the slot rule in custom
  apps) → step 5.

**Step 2** (`42cd9fb`, `eeed9bc`, `fc021f1`): the layer in every stack; the deploys made safe for the crossing.
- What: N1 measured (Results above); deploys re-exec once after a pull that moved HEAD (`SKIP_PULL=1
  OLIVA_DEPLOY_REEXEC=1`); X34 `pull --policy missing --ignore-buildable` after the build, before `down`, both
  deploys; `env_check` returns 1 on an unresolvable stack, quoting Compose and naming the YAML file that does not
  parse (also inside `compose.yaml`'s includes); queue, realtime, bind and backend guards fail too (X32 fixed;
  `cron_guard` and `run_upgrade_guards` keep returning 0 on purpose: they run after `up`); deploy banners say
  "configuration or environment"; `tests/app-layer-live.sh` (L1–L8, 24 checks, the simulation).
- Why: N1 (the crossing runs the previous `deploy.sh`), X34 (an unpullable image after `down` = outage), X32 (a
  guard that cannot read the stack said nothing and let the deploy through).
- Proven: app-layer-live 24/24, gateway-upstreams, custom-guards, compose-layout green. `verify-slot` not re-run
  after the `env_check` change (resolvable stacks only; step 9's battery runs it, agreed).
- Found during execution: the first live run's L6 failed because Compose names a YAML line, not the file, and
  the banner sent the user to `./oliva env init` (fixed: the file is found by loading each one alone); gotcha 39
  (`| grep -q` under pipefail) hit three times while writing → **X37**; two `| head` added by this phase against
  X17's rule (fixed in `eeed9bc`); `deploy-staging.sh` skips the production comparison when production's config
  does not resolve (fail open) → step 6.

**X37** (`f99759f`, between steps 2 and 3): no pipe into a reader that stops early in the product.
- What: 8 `| grep -q` captured first (upgrade-guards.sh ×2, env-check.sh ×3, verify.sh, sync.sh,
  `backend/frankenphp/migrate.sh`); 3 `| awk '… exit'` read to the end (upgrade-guards.sh, env-check.sh, deps.sh);
  CI `shell-pipes` gets a second step forbidding both (and `| grep -m`), `backend/frankenphp` included unless
  `.oliva-app` says `backend=custom`; ci.yml's `/health` content-type check without a pipe.
- Why: X37 (a guard false although grep matched, silent and pointing the safe way), found three times in steps 1-2.
- Proven: a scratch suite (not committed: stubs per site, HEAD as control, output past the pipe buffer), 22/22;
  the CI step against 16 💥 forms and 12 legitimate ones, and against HEAD's tree (lists exactly the 11);
  actionlint adds nothing (the two SC2046 warnings at lines 299/347 predate it); on the commit, in situ:
  gateway-upstreams 50, custom-guards 37, sync-slot-rule 54, all green.
- Found during execution: the 8th `grep -q` (migrate.sh) and the 3 `awk … exit`, missing from X37's inventory;
  verify's worker-mode was never exposed with Caddy's one-line JSON; known false positive of the CI regex:
  `grep -e -q` (loud). `| sed …q` is not covered (none in the product; its regex would be fragile).

**Step 3** (`e658ce9`): the layer's rules, one implementation for the four tools.
- What: `scripts/lib/layer-guard.sh` (views from `oliva_compose_views` in the helper: Oliva only, + `compose.app.yml`,
  + `compose.override.yml`; an awk flattener of the normalized `config` and a facts diff, keys only); wired into
  `deploy.sh`/`deploy-staging.sh` after build and pull, before the image gate and `down`, with `layer_status` after
  `up`; `verify` step `layer` (dev + prod, SKIP when empty); `doctor` (one line, refusals of dev and prod);
  `scripts/oliva/layer-data.txt` (Oliva's variables no file names, reserved service names); X31 (frontend HEALTHCHECK);
  `tests/layer-guard.sh`; L9–L12 in `tests/app-layer-live.sh`.
- Why: OD3 (with the amended variables rule), OD4-A/B, OD7, OD8-E/F, OD10 1–4; X31.
- Proven: layer-guard 72/72; 22/22 mutants killed, each by its own test; app-layer-live 40/40; compose-layout 56,
  gateway-upstreams 50, custom-guards 37. Not run: verify-slot (step 9).
- Found during execution: `config` folds `env_file` even with `--no-normalize`, `--no-interpolate` fails on Oliva's
  files (→ OD3's variables amended, the maintainer's decision); awk creates elements on a bare read (every added
  service "had" a healthcheck: R13 passed until the suite's first run); doctor on dev alone missed `APP_ENV: dev`;
  Compose reads `v:/v` as a Windows path and drops unused named volumes; L2's X34 check matched composer's
  "Removing" on a cold build (fragile since step 2, anchored on `>> down`). Not done here, by the runbook: the
  `env check` per-service rules (step 6), `deps.sh audit` of the layer's images (OD4-C), the guide's section on
  the layer that `compose.app.yml` points to (step 8).
- Completed in `24904cc`: R15 in every written form, O9 (dev `!reset`), the probe's `env_file` rows (2.26: never a
  key, always in `environment`); the eight announcements mutated, 8/8 red. Not done: refused keys in
  `compose.override.yml` stopping a deploy (that file is dev only; no deploy reads it).

**Step 4** (`d27646c`): slot ownership.
- What: `override_notice` removed from `sync.sh` (its file does not exist in 1.14.0) with sync-slot-rule's S10/S11;
  `tests/slot-ownership.sh` (O1–O5). Already in place from step 1: `backend compose/backend/` in `slot-paths.txt`,
  the custom template for `compose/backend/dev.yml`, R2 and its 💥 in `compose-layout`.
- Proven: slot-ownership 19/19 (O1: born default and custom resolve 1.13.2's dev `config`, values included);
  mutants of the slot line and of `compose/` in owned-paths each turn their tests red; sync-slot-rule 48/48.
- Found during execution: the only `config` difference from 1.13.2 is the top-level `x-backend-build` (an anchor, no
  service changes); O5 measured N7's custom half: the old `sync.sh` leaves the app without `compose/backend/dev.yml`
  while `compose.yaml` includes it (step 5).

**Step 5** (`b343284`): the migration, `init --adopt` and the guard `compose-layout`.
- What: `scripts/oliva/adopt-layout.sh` (the crossing found on the first-parent history; Oliva's base and version
  from `oliva-upstream`; the app's old dev deltas from canonical configs; added services copied as written, changes to
  Oliva's services in five families as resolved lines; every other case a named stop; the result built in a scratch
  worktree, proven on the four stacks and by the layer rules, then applied in one commit); `scripts/lib/compose-layout.sh`
  and `scripts/oliva/compose-layout.sha256`, wired into `verify` (step `compose-layout`), `doctor` and both deploys
  (first check, abort before anything is stopped); `init` (birth writes `compose_layout=`; `--adopt` does identity and
  layout in one run, refuses in Oliva's repository, never commits files that were untracked, explains a refused
  commit); `sync.sh` (`[LAYOUT]` on the old files and on a new file git paired with one; the closing line naming
  `init --adopt` before `verify`); `compose.app.yml` an identity path; the helper's message without `compose.base.yml`;
  `## 1.14.0` opened with the `[merge, guard: compose-layout]` action; `tests/adopt-layout.sh`; the sums drift check in
  `tests/compose-layout.sh`.
- Why: OD6 1–7; N8–N17.
- Proven: copies of the three apps by the real path (finanzas-ong and crypto-pulse through 1.14.0's `sync.sh` after
  1.7.0's tooling step, viri-engine through its own 1.10.0 one; every resolution: delete, keep, combine into
  `compose/backend/dev.yml`), each adopted with an independent Python oracle IDENTICAL; an attack battery of 28 cases
  on those copies and a custom app born at 1.13.2 (each stop named with nothing written, each carry IDENTICAL);
  19 mutants of the stops: 15 killed (by the stop itself, the proof, the layer rules, Compose, the guard, or — with
  the proof disabled — the oracle; one of them, the "Oliva changed it too" stop silenced, survived until the fix
  below); 1 policy stop whose removal still carries correctly (the app's value wins, oracle IDENTICAL); 3 edits no
  config can show (another old file, a post-crossing edit in an Oliva file, a kept override edited after the
  merge), single defences by design, each in `tests/adopt-layout.sh`; finanzas-ong's copy, renamed, after `sync.sh locks`:
  `verify` 22/22 PASS, mailpit running and the backend's `MAILER_DSN` pointing at it. adopt-layout 59/59,
  compose-layout, slot-ownership, sync-slot-rule, layer-guard, custom-guards, gateway-upstreams, bind-mounts,
  init-custom green. Not run: verify-slot (step 9), a real host.
- Found during execution: a silent success when the sums file is missing at Oliva's version (empty list, "adopted":
  now a stop); the proof's "Oliva's value kept" exception accepted a change this command had dropped (a mutant
  showed it: only for a file the app wrote); a `$$` literal read as a variable; the guard's advice was circular for
  an adopted app whose old file came back; adopt resolves `config` with empty env files, so a copy of a real app
  under its own directory name shares the real dev stack's project (and volumes) — copies are renamed before `up`.
  `init --help` printed a line of code (a fixed line range under a grown header: now up to `set -euo`).

**Step 6** (`c32ba18`): environment per service, `share`, staging's own secrets (X36), X35's check.
- What: `env_check` reads each row on the service its SLOT names (M16 flipped); the `share` KIND (app manifest only,
  a variable or a `secrets/` path, VALUE `-`); Oliva's secrets searched by value in the whole resolved block of every
  app service and of `frontend`/`gateway`/`realtime` (S3: equal, or contained at 16+ characters; healthy values only;
  a cover says what else it gives); binds of `./secrets` (or an ancestor); dev-only file announced, not refused (S4);
  the JWT key directory read from the resolved mount. Staging: `env init` (`--staging` creates) writes staging's
  secrets into `.env.staging` (mode 600, never tracked) and its pair into `secrets/jwt-staging`, mounted by
  `compose.staging.yml` on the four services; `_ec_staging_checks` (C1–C6, C3 the copied pair), failing closed when
  production's config does not resolve; `deploy-staging.sh` runs `queue_guard_staging` always. X35:
  `scripts/lib/shared-names.sh` in both deploys before `down`, `verify` step `names`, `doctor`; infra's project as
  data (`layer-data.txt`, `OLIVA_INFRA_PROJECT`). `verify`/`doctor` check staging where `.env.staging` exists (C9).
  UPGRADING `[host, guard: env]`. CI rule: 4 pipes of `adopt-layout.sh` (step 5) fixed.
- Why: OD10-5/6, OD8, S1–S5 and C1–C9 above (the maintainer's decisions of 2026-12-04); X36; X35; step 2's fail-open.
- Proven: `tests/env-secrets.sh` 84/84 (P, M, V incl. repeated values, D, B, I, S, C9; every output searched for each
  secret and each 8-character substring of one: none, with a planted control found); 24/24 mutants killed, each by
  its own case; `tests/staging-secrets-live.sh` (the simulation, real deploys): a token signed by staging's backend
  INVALID in production and the reverse, controls VALID; each hub refuses the other's key; staging on production's
  `APP_SECRET`, and on a copied pair, abort before `down` with staging serving; another project's `pdf` on `data_net`
  stops `deploy.sh` before `down`; no secret fragment in 1439 lines of deploy output (22/22). `tests/shared-names-live.sh`
  22/22 (the app sorting before and after `data_net`). Suites green: layer-guard, custom-guards, gateway-upstreams,
  compose-layout, slot-ownership, init-custom, bind-mounts, image-identity, adopt-layout, sync-slot-rule.
  Not run: verify-slot (step 9), a real host. Not testable here: Docker < 25 (no DNSNames) → the guard turns red by
  construction (`docker inspect` template fails: "not checked, so not passed").
- Found during execution: with the realtime profile off, `realtime` was not "this stack's", so another project's
  `realtime` answering `MERCURE_URL` passed (Oliva's service names now always count); `IFS=$'\t'` collapses an empty
  field (a container with no project label shifted the columns: `|` separator); the share suggestion listed both
  rows of a `same:` pair (one row per distinct value now); the step-5 `adopt-layout.sh` carried 4 pipes the CI rule
  forbids (caught by running the CI check locally); `bind-mounts`/`gateway-upstreams` set staging up by copying the
  example, which C2 now refuses (they use `env init --staging`).

**Step 7** (this commit): CI and the audit.
- What: `oliva_build_targets` in the helper (every service with `build:`, profiles included, one per image) and
  `./oliva compose-files <stack> --github-output` (`files`, `targets`, `stack`), replacing the unused
  `--github-env`; the `tests` job builds those targets with `OLIVA_STACK` per step and runs
  `OLIVA_VERIFY_ONLY=layer ./oliva verify` after `up --wait` (rules + `layer: <svc> healthy`); `verify`:
  `OLIVA_VERIFY_ONLY` (only the named steps, an unknown name an error), the layer step prints `layer_status`
  when the dev stack is up; job `app-layer` + `tests/app-layer/ci.sh` (a born app with `pdf`: prod built first,
  `:prod` and no `:dev` (N4), then dev, `up --wait`, the backend reaches it, hadolint's list, the two crash-loop
  💥); job `compose-ends` (2.26.0 downloaded and the runner's: the probe, `layer-guard.sh`, `env-secrets.sh`);
  job `lint-layer` (`layer_dockerfiles`, hadolint not blocking); `env-contract` also checks staging;
  `image-scan` runs `env init` first; `deps.sh` `layer_images`/`layer_scan_list` in `scan_images` (OD4-C:
  pulled by reference, built by name when present through the daemon's socket, a moving reference announced,
  an unreadable layer a failure). `tests/ci-helpers.sh`. `env-check`: staging's fixes name `.env.staging`.
- Why: OD9 1–8, OD4-C, N4. OD9-9 (the guide's example workflow) is step 8's.
- Proven locally, then on the branch's CI (below): `tests/ci-helpers.sh`
  28/28; 13/13 mutants killed, each by its own case (a mutant that ignored `OLIVA_VERIFY_ONLY` ran the whole verify
  and left a stack up: the suite now removes its project's containers on exit); `tests/app-layer/ci.sh all` (the N4
  control reproduced: a prod build with no `OLIVA_STACK` tags `:dev`; with the outputs, `:prod` and no `:dev`; `up
  --wait`, `layer: pdf healthy`, the backend reaches `http://pdf/`, both crash-loop 💥 red); `custom-backend/ci.sh`
  (full `verify` after the `OLIVA_VERIFY_ONLY` change); actionlint: only the two SC2046 that predate the phase.
  Suites green: env-secrets 85, layer-guard, custom-guards, gateway-upstreams, compose-layout, slot-ownership,
  init-custom, bind-mounts, image-identity, adopt-layout, sync-slot-rule, deps-base-images.
- Found during execution: `./oliva compose-files <stack> --files` exited 1 on every stack since step 1 (a loop
  ending on a false `[[ ]]`, gotcha 27): CI's `{ …; } >> $GITHUB_OUTPUT` steps would have failed the first
  branch run; `--github-env` would have leaked `OLIVA_STACK` across a job's steps (outputs instead, N4's text
  amended); fixed targets dropped, but without dedup bake builds the backend's image five times; the
  `compose-layout` 💥 for a hand-written `files:` silently stopped applying when the line changed (it now
  checks the mutation happened); step 6's staging messages said "set … in .env" (production's file).
  Not run here: Compose v5 (downloading it to a side plugin directory was refused by the sandbox): the
  `compose-ends` job is the proof, on the branch's run.
- The branch's first `workflow_dispatch` (run 47398841802, 2026-12-04): 13 of 16 jobs green on the first try,
  `tests` building from the derived targets included. Red, all three in the new tests, none a guard letting
  something through: (1) `layer-guard.sh` G1 on 2.26.0: the workflow exports `COMPOSE_PROJECT_NAME`, and on
  2.26.0 it wins over `-p` when interpolating `${COMPOSE_PROJECT_NAME}` (the guard rightly refused the
  resulting `oliva-ci-pdf:staging`; the suite now unsets `COMPOSE_*`); (2) R1/O4 on the runner's Compose: it
  validates `container_name` against `[a-zA-Z0-9][a-zA-Z0-9_.-]+`, so `x` no longer resolves (a valid name
  now); (3) `app-layer`'s first 💥: `busybox:1.36` not on the runner, so the image's own HEALTHCHECK could not
  be known and the rule announced instead of refusing, as designed (OD4-B, M14: a deploy checks after the
  pull); locally the image was cached. The script now pulls it first, as a deploy would.
- **The branch's second run (47400027184, 2026-12-04): 16/16 green** — the proof the step asked for: `tests`
  from the derived targets with the layer step, `app-layer` (N4 tags, `pdf healthy`, both 💥), `compose-ends` on
  2.26.0 and on the runner's **v5.1.3** (layer-guard and env-secrets whole), `lint-layer` (nothing to lint in
  Oliva, said), `env-contract` with staging, `image-scan` after `env init`.
- **Step 8** (docs):
  - What: the guide's section "The app's compose layer" (whose file, what goes where, the refusals with their
    reason, dev-only, images, secrets and `share`, staging, where it is checked, the app's own workflow
    (OD9-9), the PDF-renderer example); every old file name and hand-written list replaced in `docs/oliva/`,
    the README and the guide's runbooks (staging: `env init --staging`, its own secrets and key pair; shared
    infra: Compose 2.26.0, X35's check); `## 1.14.0`: the `[merge]` 1.13.0/1.13.1 note (N5) and the crossing's
    `[host]` action (N1, from step 2's measurement); `backend-contract.md` (custom dev = `compose/backend/dev.yml`,
    the app's); `actualizaciones.md` (ownership, extension points, the adopt step); `./oliva help` (the second
    job, `env --staging`, `--backend=custom`); the `AGENTS.md` template; roadmap; friction log X27, X34 fixed.
  - Found: (1) **the example as first written was wrong**: `environment: PDF_URL` on `backend` is redundant
    (Oliva's services load `.env` through `env_file`, which `config` folds in, so the layer step showed only
    `depends_on`); measured that the guard still refuses an Oliva variable set to its own value (dev sees no
    diff, prod does: `verify` reads both); the example now passes the variable through `.env` and says
    `environment:` is for the app's own services. (2) The services table still told an app to remove the
    `rabbitmq`/`scheduler` blocks from Oliva's file, which the `compose-layout` guard now stops on (and
    `rabbitmq` has been behind `queues` with no dependents for a while): rewritten, concepts.md too. (3) The
    writable-bind row overstated the rule (refused in staging only).
  - Proven: the example extracted from the guide (not retyped) into a born app: layer step PASS dev and prod,
    `up --wait` green with Gotenberg 8, `layer: pdf healthy`, the backend reads `PDF_URL` from `.env` and gets a
    real `%PDF-` back. `tests/compose-layout.sh`: what people read (no old name outside a pre-1.14.0 line, no
    hand-written list; 💥 ×2) and the six places of `init --adopt`'s second job (💥 guide and help in the suite;
    each of the other five removed alone in scratch: named alone). `lint_upgrade_actions 1.14.0` rc 0. 12
    static suites green; shellcheck: no new warning.
- **Step 9** (in progress, 2026-12-04; the release part not done yet):
  - Suites: the static half of the planned `tests/app-layer.sh` is `tests/layer-guard.sh` + `tests/compose-layout.sh`
    (not duplicated). `tests/app-layer-live.sh` gains **L13**, standalone production by the README's commands (no
    deploy script exists for it): 43/43. Found: **two live suites had gone stale since step 6** (never re-run after
    it): their simulated infra postgres was a `docker run` with no project, which X35's check rightly refuses, and
    staging was made with `cp .env.staging.example`, which X36's check rightly refuses. Fixed in the suites (infra's
    project label, decision S5; `env init --staging`, the runbook's step 2), not in the product: both refusals are
    the design. `gateway-upstreams-live` green after the same two fixes.
  - The four copies by the real path, the final code as a test release 1.14.0 cut like `release.sh`: viri-engine
    (its own 1.10.0 `sync.sh`: its `check` dies with 141, X17, fixed in 1.11.0 and already noted; `start` works),
    finanzas-ong and crypto-pulse (1.7.0's tooling step, then 1.14.0's `sync.sh`: `[LAYOUT]` named), an app born at
    1.13.1 with its own dev edit (its `sync.sh` died after the merge, X33, as N5 predicted; 1.13.2's and 1.14.0's
    notes followed: git paired the old override with `compose/backend/dev.yml`, `--theirs` + `git rm`). Every
    conflict resolved as its label says (crypto-pulse's `.env.backend` per 1.6.0's action: its tracked secrets
    dropped, never printed). `init --adopt` on each: viri-engine (backend volume), finanzas-ong (mailpit +
    `MAILER_DSN` to `compose.override.yml`, its old AGENTS.md set aside), crypto-pulse (nothing to carry), the
    1.13.1 app (its mail catcher); each proof passed. `sync.sh verify`, each on other host ports in parallel with
    the live suites: **all four green** (viri 22, finanzas 22, crypto-pulse 19 with its own `OLIVA_VERIFY_SKIP=schema`,
    the 1.13.1 app 21). The first runs were red only where a guard asked what the app owes: the realtime profile
    (1.10.0's action) for finanzas-ong and crypto-pulse, and crypto-pulse's known HNSW schema drift (its memory: red
    on purpose, skipped).
  - Found at the next session's start (`doctor`'s env section empty): **`./oliva env check` exited 1 printing
    nothing** whenever the stack had `realtime` (every app that followed 1.10.0's action, every `--demo` app) or a
    `share` row. Step 6's `_ec_svc_covers` ended on a loop whose last `[[ ]]` was false, and `env.sh` ran
    `env_check` as a plain command under `set -e`; the deploys (`if !`), `verify` (`|| rc=1`) and every suite
    (`&&` chains) call it out of `set -e`'s reach, so all of them, the four copies' `verify` included, were right
    and blind to it. Fixed twice, independently (the function returns 0; `env.sh` calls it like the others), each
    half alone enough (both reverted: rc 1, 0 lines). `tests/env-secrets.sh` section X runs the command as people
    do (its own process; realtime on in dev, prod, staging; a share row; an error printed with rc 1): 5/5 red on
    the old code with empty output, the suite 90/90 after. A scan of every function ending in a short-circuit
    found two more of the same shape, both from before the phase and harmless today (`_qg_load_env`, `deps.sh`'s
    EOL lines): left, noted.
  - M12's gaps measured (the epic, M12b): a cold build is the same build on 1.13.2 and on the final code (same
    images, steps and vertices; times within network noise); `doctor` with the stack up 1.20 → 2.03 s (+0.4 s of
    it `layer_guard` on an empty layer: no short cut, the maintainer's decision). Found: X38 (recorded, open).
  - **The whole battery on the final code** (`2231ae1`, 2026-12-04), every suite green: adopt-layout 59,
    ci-helpers 29, custom-guards 37, env-secrets 91, gateway-upstreams 50, sync-slot-rule 48, slot-ownership 29,
    compose-layout 66, layer-guard 77, bind-mounts 35, init-custom 38, **verify-slot 72** (not run since step 5),
    probes 13, image-identity 15, image-gate 23, app-layer-live 43, gateway-upstreams-live 21, shared-names-live 22,
    staging-secrets-live 23, `app-layer/ci.sh all` (N4 control and tags, `pdf healthy`, both 💥), custom-backend
    `ci.sh` 28 (CONFORMANT), `negatives.sh` 10/10 breaks caught, `compose-semantics-probe` (2.26.0: every row as
    measured in M2/M13), `./oliva verify` in this checkout 20 PASS (layer, names, ci-build SKIP as they should),
    `./oliva conformance` CONFORMANT (D1, D2). No cleanup left a network or stack behind. Found: shared-names-live
    could not birth its app from a clean tree (its working-tree commit lacked `--allow-empty`; written while step 6
    had uncommitted work): fixed in the suite, then 22/22.
  - Not done yet:
    the audit, merging into `main`, `UPGRADING.md` dated, the `agent-commits.md` entry, `release.sh 1.14.0`, the
    branch's CI run (needs a push).
