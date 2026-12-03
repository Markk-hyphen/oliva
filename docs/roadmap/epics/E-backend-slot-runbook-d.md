# Runbook — the backend slot, phase D (1.14.0): services of the app's own, in every stack

How to execute phase D of [`E-backend-slot.md`](E-backend-slot.md). Written for a session with no
memory of the planning, possibly run by a smaller model. Phase C's runbook
([`E-backend-slot-runbook-c.md`](E-backend-slot-runbook-c.md)) is the model for method and tone; its
step 10b (the gateway knobs, X26) is where this phase was found.

Markers: **⚠** a dangerous point · **🔍 re-check** an assumption to measure before acting ·
**💥** a deliberate break that MUST turn red; if it stays green, the step is not done.

**Phase D in one line:** an app gets one compose layer of its own, loaded last in every stack (dev,
prod, shared infra, staging) by every tool through one helper, checked by the same guards as Oliva's
services plus the ones a layer needs; `docker-compose.override.yml` becomes Oliva's, so every
compose file has exactly one owner. **Design is decided after measuring** (step 0): this runbook
fixes the questions, the measurements and the proofs, not the answers.

**State:** reviewed with the maintainer, point by point (2026-12-02): QD1–QD7 confirmed; OD1–OD10,
M1–M16 and the steps accepted as framed. Step 0 started 2026-12-02: **M1–M17 are done**
(results in the epic, "Phase D measurements"). M13 on the runner added OD11 and M17 (below). Deciding
OD1–OD11 with the maintainer (the gate of step 0) started 2026-12-03: decisions and reasons in the epic,
"Decisions for phase D". **Decided: OD1, OD2, OD11, OD5, OD3, OD4, OD7, OD8, OD6, OD9** (OD5 refines OD1's file list: `compose/<slot>/dev.yml`). X33 ships first, alone, as 1.13.2. The static probe behind M2, M3, M5 and M13 is
`tests/compose-semantics-probe.sh`: re-run it on any Compose version in question.
Branch to create: `feat/backend-slot-d`, from `main` at 1.13.1. **Size:** larger than X26 (34 lists,
every guard, the sync, `init`, CI, the apps' migration): about one session for step 0, two or three
for steps 1–8.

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

## Decisions already taken (do not reopen)

| # | Decision |
|---|---|
| QD1 | **`docker-compose.override.yml` becomes Oliva's** (owned, synced, never edited by an app). The app layer is the **only** compose place of an app, in every stack, dev included. Every compose file has one owner, which ends the override's merge conflicts on every sync |
| QD2 | **The layer adds services, and may modify Oliva's services, if the measurements (M3, M4) show no real problem.** If modifying through the layer adds real complexity or risk, the layer only adds services (the standard for that) and modifications keep today's mechanisms. Decided after step 0, with the measurements in hand |
| QD3 | **Measure everything before each design decision.** Step 0 is a measurement phase; its results are reviewed with the maintainer, point by point, before step 1 |
| QD4 | Phase D of this epic; release **1.14.0** (a feature: minor, by semver) |
| QD5 | **One helper builds every compose file list** (accepted 2026-12-02). Today the list is written by hand in 34 places of 11 files, plus implicit `docker compose` calls that rely on the default files: adding a layer by hand there guarantees a silent miss. A test fails on any compose file list outside the helper |
| QD6 | **The current apps may be changed as needed.** The best design for Oliva and future apps wins; moving the existing apps' changes to another file is accepted. The migration must exist, be loud (an upgrade action with a guard where state can be checked) and lose nothing |
| QD7 | **Nothing silent.** Whatever the layer adds or changes in Oliva's services is announced on every run, like every replacement in Oliva; whatever breaks isolation stops a deploy before `down` |

## Decisions to take after step 0

Each names the measurements that decide it. None is taken in advance. The "leaning" column is a
hypothesis written during the review, there to be confirmed or knocked down by the measurement,
never to skip it.

| # | Question | Decided by | Leaning (to be measured) |
|---|---|---|---|
| OD1 | The file layout: one app file for every stack, one for every stack plus one for dev (the `mailpit` case), per stack, or a directory of fragments like `gateway/app.d/`. Names | M2, M5, M7, M17 | two files (all stacks + dev): M5 showed a profile cannot keep a dev change out of production. M17 offers Compose's own `compose.override.yaml` as the dev file (optional, discovered everywhere, last); staging may add one (OD8) |
| OD2 | How a bare `docker compose` in dev loads the layer: `COMPOSE_FILE` in `.env`, `include:` in the override, a wrapper (`./oliva compose`), or something else | M2, M13, M17 | after M13: (b′), an Oliva `compose.yaml` with one `include` path list, the only option that resolves like `-f` on every version and from subdirectories; (a) goes silent from a subdirectory on Compose ≥2.40, (b) resolves differently from `-f` on v5. M17: the rename is required for correctness (the old override would load twice, above the layer); variant (b″) adds the app's dev file as `compose.override.yaml` |
| OD3 | QD2 in practice: modifications allowed or not; if allowed, which keys, which are forbidden (isolation) and what is announced | M3, M4 | allowed and announced, unless a key appends silently (`ports`, `env_file`) in a way the guards cannot see. Added 2026-12-03: bind mounts of the checkout in the layer (production and staging share the directory on a host) |
| OD4 | Images the app builds: naming per stack (dev, prod, staging) so they never collide (X25); whether the image gate or a declared healthcheck applies to them | M6, M10 | after M6: the stack as a variable the helper exports (`${COMPOSE_PROJECT_NAME}-<svc>:${OLIVA_STACK}`), and that form required for any `image:` on a building service (M4: any other name renames a host-wide tag); no contract gate for arbitrary services, a declared healthcheck may be required |
| OD5 | A custom backend's dev blocks (written by `init` into the override today): where they go once the override is Oliva's | M10, M9 | measured (M10): the default backend's dev blocks move to an Oliva file loaded only for `backend=default` (split identical to today for both slots); cancelling from the layer restates Oliva's base and leaks keys Oliva adds later. M9: with (b′) a tracked `compose.yaml` cannot choose by slot, so the file is `backend/compose.dev.yml`, always included: the slot rule makes it Oliva's (synced) in a default app and the app's (its own template, never synced) in a custom one; paths in it resolve against the project directory through `include` and `-f` (2.26; not yet on the runner) |
| OD6 | The migration of an override an app edited: automatic extraction into the layer, a labelled action plus a guard, or both | M9, M15 | measured: after the merge, from history (first parent, merge base), in code the merge brought; extract when the proof holds, stop naming removals, variables and forbidden keys; the guard is Oliva's compose files differing from their version (a carried edit leaves `config` unchanged). The merge step cannot do it: it runs the app's previous `sync.sh` |
| OD7 | Networks of an app service per topology (standalone, shared infra: `data_net`, `proxy_net`) and its defaults | M8 | the template puts `app_network`; a layer service without it is an error; `data_net`/`proxy_net` explicit and announced. Added 2026-12-03: `data_net` is shared like `proxy_net`, so the alias rule applies to both (inferred, a 💥 in step 2) |
| OD8 | Staging: the layer in the staging stack, per-stack differences, and staging never inheriting production's out-of-stack targets (the X26 rule). Today `.env.staging` reaches the backend only, as an `env_file` | M7 | after M7: the staging stack interpolates from `--env-file .env --env-file .env.staging` (the helper adds it; Oliva's own staging `config` measured byte-identical with it), so `${VAR}` in the layer takes staging's value; `COMPOSE_PROFILES` in `.env.staging` then applies to staging (decide). `env_file: .env.staging` on an app service is forbidden (it reaches production on a shared checkout). Added 2026-12-03 (epic, "Decisions for phase D", staging table): an interpolated variable that `.env.staging` does not set silently takes production's value, and `env_file: .env` on a layer service always does: both need a guard |
| OD9 | CI (`ci.yml` is Oliva's): the layer's services built and started in the jobs; how an app tests its own services. Only `ci.yml` is Oliva's: an app can already add workflows of its own | M11 | Oliva's job starts the stack with the layer and checks its services start and become healthy; domain tests of a service are the app's, in its own workflow |
| OD11 | The minimum Compose version Oliva supports from 1.14.0, how it is checked (`doctor`, `verify`, the deploys before `down`), and how CI tests both ends (the runner has v5, a host may have 2.x) | M13, M11 | the layer relies only on behaviour measured identical from the minimum to the latest; a version guard that names the fix; CI runs the semantics probe (or the static suite) on the minimum too |
| OD10 | What `verify`, `doctor`, `env check` and the deploys say about the layer: services added, Oliva services modified (which keys), the secrets of the app's services, isolation errors before `down`. An app with no layer sees nothing new; one line per fact | M14, M16 | drafts measured (M14): one block before `down` (added, modified with keys, `!!` per broken rule, aborting), one status line after `up`, a `verify` step `layer`, one `doctor` line; `env_file` rules read the layer's text (config inlines it); healthcheck known only after build/pull |

## Pre-flight (done 2026-12-02)

| # | Question | Result |
|---|---|---|
| PF1 | Compose version | 2.26.0 on the maintainer's machine; **v5.1.3 on CI's runner** (ubuntu-26.04, Docker 29.4.2), latest release v5.8.1 (M13). Behaviour differs between them: **OD11** |
| PF2 | Where compose file lists are written by hand | **34 lines in 11 files**: `deploy-staging.sh` 6 (incl. `PROD_CONFIG`), `verify.sh` 6, `conformance.sh` 5, `down-staging.sh` 4, `down.sh` 3, `deploy.sh` 3, `ci.yml` 3, `lib.sh` 1 (a file test, not a list), `env.sh` 1, `image-gate.sh` 1 (usage comment), `oliva` 1 |
| PF3 | Implicit calls (bare `docker compose`, default files = base + override) | about 26 in 8 scripts (`verify.sh` ~15, `init.sh` 3, `env.sh` 2, `conformance.sh` 2, the four deploy/down scripts 1 each). Exact inventory in **M1** |
| PF4 | Ownership today | The four overlays and `ci.yml` are Oliva's; the override is SHARED (`owned-paths.txt`, informative list); `gateway/app.d/` is the app's (precedent) |
| PF5 | What the apps put in the override | see "What the apps actually do" above; all dev, none reaches production (impossible today) |
| PF6 | Custom backends | `init --backend=custom` rewrites the override's backend-image blocks (`OLIVA_BACKEND_IMAGE_SERVICES`) from a template. Under QD1 those blocks cannot stay in an Oliva-owned file: **M10** |
| PF7 | How `sync.sh` treats an Oliva file an app changed | classifies conflicts by `owned-paths.txt` and prints "Drift" (`sync.sh:184`, `:300`). Behaviour for an override that turns owned while the app has edits in it: **M9** |
| PF8 | Lessons from 1.13.x that apply | X30: an environment variable (`COMPOSE_PROJECT_NAME`) silently changed which image a tool built. `COMPOSE_FILE`, `COMPOSE_PROFILES` and `COMPOSE_PROJECT_NAME` in the shell or `.env` must have a defined place in the helper (**M13**). X25: a same-named project shares images and volumes (**M6**) |

## Method (every step)

1. **Step 0 measures; nothing is designed before its results are reviewed with the maintainer.**
   Each measurement: the question, how it is measured (commands, on throwaway copies), the result
   (numbers and output, not impressions), and the decision it feeds. Results go to the epic, section
   "Phase D measurements" (ids `M…`).
2. Then the decisions OD1–OD11, written in the epic ("Decisions for phase D", ids `QD…`), each with
   its reasons and the measurements behind it. This runbook's steps 1–8 are then confirmed or
   rewritten to match them **before** coding.
3. One commit per step on `feat/backend-slot-d`, its proof in the message.
4. Build it, prove the positive case, then **every 💥 of the step**, each alone, restored after.
   A 💥 that stays green is a bug in the step.
5. **Never touch the real apps.** Throwaway copies under the session's scratch directory, **named
   differently from the app** (X25). The deploy tests use the shared-infra simulation (phase C's
   runbook, "The shared-infra simulation"; **⚠ `deploy.sh` deletes `*.md` and `docs/` of the
   checkout it runs in: never in `~/oliva`**).
6. Test helpers are never named after a system command (`cut`, `head`…): they shadow it inside the
   libraries a suite sources (found twice in 1.13.x).
7. After the last step, **the whole battery once on the final code**, and a CI run on the branch
   (`workflow_dispatch`) before the release: 1.13.0 showed that the runner differs from the
   maintainer's machine (image store, environment).

## Sensitive points: where something can fail silently, and what makes it blow up

| Point | Silent failure it could hide | 💥 that must turn red |
|---|---|---|
| The helper | a script still building its own list: the layer missing in that one stack | the drift test: a `-f docker-compose` written outside the helper fails it; remove the layer from one stack in the helper and the stack's tests fail |
| Implicit dev calls | a bare `docker compose` in a script resolving base + override only | in M1's inventory, every implicit call either goes through the helper or is listed as dev-on-purpose; a service only in the layer must appear in each tool's view (`verify`, `doctor`, `env check`) |
| Dev loading (OD2) | a developer's `docker compose up` silently without the layer | a service only in the layer must be running after a bare `docker compose up` in a fresh born app, **and after one run from `backend/`** (M13: `COMPOSE_FILE` in `.env` is ignored there on Compose ≥2.40) |
| Compose version (OD11) | a design that works on the runner's v5 and not on a host's 2.x, or the reverse (M13: `include` changed meaning in v5.0.0) | Compose below the minimum: `doctor`, `verify` and the deploys say so before `down`; the static suite run on the minimum and on the runner's version, both green |
| Dev-only changes (M5) | a dev value on an Oliva service (`MAILER_DSN: smtp://mailpit…`) reaching production because it was written in the all-stacks layer | the case in the all-stacks layer: announced in production as a modification of `backend` (QD7), and, if M4 shows it can be seen, flagged as pointing at a service the stack does not have |
| Stray override (M17) | a `docker-compose.override.yml` left by a sync conflict, or both override names present: Compose loads the first silently, or drops one with a mere warning | after the migration, either file present: `doctor`, `verify` and the deploys name it, with the fix |
| Rename in the sync (M17) | the app's override edits carried silently into Oliva's renamed file by git's rename detection | a fork with edits, synced across the rename, either way git detects it: the edits end in the app's layer or the sync stops naming them |
| Printed commands | a stack command printed for people (13 today, M13) deploying production without the layer | none of Oliva's docs or messages lists compose files by hand; a test greps for it, like the helper's drift test |
| Missing layer | a tool erroring, or worse ignoring, when the app has no layer | an app with no layer: every tool green and silent; an app with an empty or invalid layer: a clear error naming it |
| Merge semantics (OD3) | a modification that appends where it should replace (`ports`, `volumes`, `env_file`) | per key, the resolved `config` equals the expected one on the four stacks (M3's table becomes the test) |
| Isolation | `container_name`, `name:`, a fixed image tag, published ports on shared infra, `network_mode` reaching another app | each one in a layer stops a deploy before `down`, the old stack serving |
| `proxy_net` alias (M8) | two apps each with a layer service named `pdf` on `proxy_net`: the edge's requests split between them (measured 6/4) | a layer service on `proxy_net` without a project-derived alias: refused before `down` |
| `data_net` per topology (M8) | a layer that names `data_net` works on shared infra and is invalid (or fails at `up`) standalone | the same layer deployed standalone and shared: both reach the database, or a clear error before `down` |
| Network default | an app service on Compose's `default` network: the backend cannot reach it, nothing says so | a layer service without `app_network` is an error (or attached by default, per OD7), measured by a real call from the backend |
| Secrets | a layer giving `.env` to a service that should not have it | `env_file: .env` on the gateway through the layer: `env check` red (as today) |
| Secrets of the app's services | a layer service running on an empty or placeholder secret, unchecked (M16) | a placeholder in a layer service's secret declared in the app's manifest: `env check` red, a deploy stopped before `down` |
| Modified Oliva services | a change to `backend` nobody sees | every modification of an Oliva service is announced by `env check`/`verify`/the deploys, naming service and key |
| The old `sync.sh` (M9) | 1.14.0's sync is run by each app's previous script (1.5.1, 1.10.0 today): a migration placed in the merge step never runs | the migration proven on copies synced with the apps' own old scripts, not this checkout's |
| Extractor (M9) | an edit dropped because the diff missed it, or a variable's default resolved away | the proof (`config` of Oliva + layer equal to the app's, two views) on every app; a removal, a variable, a forbidden key: stop naming it |
| `sync.sh` exit (X33) | a sync that ends with rc 1 and no message after a clean merge | the sync suites assert rc 0 and the final line, default and custom apps |
| Owned override | an app's edits lost in the sync that makes it Oliva's | copies of the apps with edits: after the sync the edits exist in the layer (automatic) or the sync stops and names them (manual); never lost silently |
| Custom backends | the default backend's dev mounts (Symfony source) applied to a custom backend once the override is Oliva's | a custom app's dev `config`: no PHP mount, no FrankenPHP option, on its backend-image services |
| Staging | a layer service pointing staging at production's data (M7: every interpolated value and every `env_file: .env` does today) | the X26 rule for anything out of the stack: staging has its own value or the default, announced |
| Staging into production (M7) | a layer giving an app service `.env.staging` as an `env_file`: production reads it too, from the same checkout | that key in a layer: refused before `down`, naming the service |
| A layer's `${VAR}` on an Oliva service (M7) | `MAILER_DSN: "${MAILER_DSN}"` on `backend` in the layer: staging's backend gets production's value although `.env.staging` sets it | staging stack with the case: the backend resolves staging's value (the interpolation fix), checked on the resolved `config` |
| `image:` on a building service (M4) | the build tagged with whatever name the layer wrote: `image: alpine:3.20` on `backend` overwrote that tag host-wide and the deploy stayed green | an `image:` not of the form `${COMPOSE_PROJECT_NAME}-…` on any service with `build:`: stops a deploy before the build, naming service and value |
| Unresolvable stack (M4) | every guard returns 0 on a stack Compose cannot resolve; the deploy stops later at `build` saying "the build failed" | an invalid layer (broken YAML, `profiles: [never]` on `backend`): the first guard stops, naming the file, before any build |
| Images the app builds | dev, prod and staging builds sharing one tag | build all three: three tags; a same-named copy still refused (X25 guard, if built) |
| Healthcheck (M11) | a layer service in a restart loop with no healthcheck: `up --wait` says `Healthy`, CI and the deploys stay green | a crash-looping layer service: red in CI and a deploy stopped, or the service refused for having no healthcheck |
| Default file by slot (M10) | the default backend's dev file loaded for a custom app: `bind_guard` catches it on `backend` (FrankenPHP files) but `migrate`, `worker`, `scheduler` get Symfony's mounts silently when the directories exist | the helper choosing the file by `.oliva-app`: a custom app's dev `config` has none of the default's mounts on any of the five services |
| CI | the layer's services never built or started in CI | a born app with a layer service: CI's stack shows it running |
| `down` scripts | a layer service surviving a deploy (profiles: the `--profile '*'` lesson) | a profile-gated layer service is gone after `down*.sh` |
| The three apps | 1.14.0 breaking one on sync | copies of the three, migrated as the release says: `verify` green or every red explained and fixed in Oliva |

## Step 0 — measurements

Every measurement on a throwaway copy, never in `~/oliva` (except read-only greps). Each result is a
table in the epic. Time box: the whole step is about one session.

**Order.** M1 (the inventory) and M2 (loading the layer in dev) condition almost everything else:
they go first. **If M2 shows that no loading option works in dev, OD1 is reopened with the
maintainer before measuring further.** Then M3, M13, M5 and M17 (static, cheap); then the ones that need
containers or the simulation (M4, M6–M8, M10, M11, M16); then M9 and M15 (the apps), and M12, M14.

**M1 — inventory of every compose invocation.** Every `docker compose` in `scripts/`, `oliva`,
`ci.yml` and `tests/`: file:line, the stack it means (dev, prod, shared, staging, harness), whether
the list is explicit or implicit, and whether the layer must be in it (the conformance harness, for
one, must stay hermetic). Output: the table the helper must cover, with no row unclassified.

**M2 — loading the layer in dev.** For each option, in a fresh born app with a layer that (a) adds a
service, (b) modifies an Oliva service, and (c) is missing:
- `COMPOSE_FILE` in `.env`: does a bare `docker compose` honour it; does it leak into the scripts
  that pass `-f`; what it does on a production host whose checkout also has the override.
- `include:` in the (Oliva-owned) override: is a missing file an error; can an included file
  modify a service the including files define, or only add (Compose's `include` refuses conflicts:
  **🔍 measure**); `!override`/`!reset` across an include.
- A wrapper (`./oliva compose …`): what a developer loses (IDE integrations, muscle memory).
- Compose's own discovery (`compose.override.yaml`, profiles) for anything else that loads by itself.
Result: per option, the three cases' outcome and the cost. Feeds OD1, OD2.

**M3 — merge semantics of a later file, per key.** With the layer last, on the four stacks:
`environment`, `env_file`, `volumes` (by target), `ports`, `depends_on`, `networks`, `command`,
`entrypoint`, `image`, `build`, `profiles`, `healthcheck`, `deploy`, `labels`, `user`; and Compose's
`!override` and `!reset` (2.24+). For each: appended, merged or replaced, and what a modification
there could break. Result: the key table that becomes OD3's allow/forbid list and a test.

**M4 — what today's guards see in a layer.** A layer that, one at a time: adds a service; adds an
environment variable to `backend`; adds a bind mount to `backend` in prod; gives `env_file: .env` to
the gateway; sets `container_name`; uses a fixed image tag; publishes a port on shared infra; leaves
a service on the `default` network; adds a service with `network_mode: host`; adds a profile-gated
service; sets on `backend` a value that names a service only the dev layer has (`MAILER_DSN:
smtp://mailpit:1025`, M5's silent case). The guards that parse `docker compose config` are run on the
maintainer's 2.26 **and** on the runner's v5 (a throwaway `workflow_dispatch` branch, as in M13): their
output format is the same only if measured. Run `env check`, `bind_guard`, `build_guard`, the queue/realtime guards, the image gate, the
project guard, `verify`, and a real `deploy.sh` in the simulation. Result: per case, caught (by
which) or silent. The silent ones are the new guards. Feeds OD3, OD7, QD7.

**M5 — dev-only services** (`mailpit`). Options: a profile in a single layer (and what keeps it off
in production: the host's `COMPOSE_PROFILES`), a dev-only layer file, or Compose's
`develop`/profiles features. Measure what a deploy starts, what `down*.sh` removes, what a developer
types. Feeds OD1.

**M6 — images the app builds.** A layer service with `build:`: the image name Compose gives it in
each stack, with and without `image:`; whether dev, prod and staging builds collide; what the image
gate, `build_guard` and the cleanup in the tests need to know. Feeds OD4.

**M7 — staging.** The layer in the staging stack (`-p <app>-staging`, four overlays): what differs,
what a service pointing out of the stack inherits from production's `.env`, and whether staging
needs per-service values of its own (the X26 rule). Feeds OD1, OD8.

**M8 — networks per topology.** A layer service that the backend calls, that calls the database,
and that the gateway routes to: what it needs on standalone and on shared infra (`app_network`,
`data_net`, `proxy_net`), measured by real calls in the simulation. Feeds OD7.

**M9 — the override turning Oliva's.** Copies of finanzas-ong and viri-engine (with their edits),
synced to a synthetic release where the override is owned: what `sync.sh` does today (conflict,
drift line, silent overwrite), and whether the app's edits can be extracted mechanically (the
diff of the app's override against Oliva's at its version) into a layer that resolves to the same
`config`. M17 adds: Oliva renaming the override makes the merge's outcome depend on git's rename
similarity (clean and silently carried into Oliva's file, or `modify/delete`); measure the extraction
**before** the merge, from the app's pre-sync tree, and both outcomes on the copies. Feeds OD6.

**M10 — custom backends.** Today `init` writes the override's backend blocks. With an Oliva-owned
override that keeps the default backend's dev blocks (Symfony mounts, `user:`, FrankenPHP options),
can the layer cancel them (`!reset`, `!override`) for the backend-image services, so the resolved
dev `config` equals today's custom one? Or must the owned override stop carrying backend-specific
dev blocks (moved to a default-only file)? Feeds OD4, OD5.

**M11 — CI.** Every job of `ci.yml` that builds or starts a stack: what it would need to include the
layer through the helper, and how a born app's layer service would be built, started and checked
there. Feeds OD9.

**M12 — cost.** Time added by the helper and the layer to `verify`, a deploy and `doctor` (expected
none; measured).

**M13 — environment interplay.** `COMPOSE_FILE`, `COMPOSE_PROJECT_NAME`, `COMPOSE_PROFILES` set in
the shell and in `.env`, against the helper's lists, on the maintainer's machine and on CI's runner
(a `workflow_dispatch` run printing `docker compose version` and the resolved files). The X30
lesson: no variable may make two tools resolve different stacks. Feeds OD2.

**M17 — the price of (b′): renaming Oliva's base** (added after M13). With an Oliva `compose.yaml`
next to `docker-compose.yml`, Compose warns on every command; silencing it means renaming the base and
the override (e.g. `compose.base.yml`, `compose.dev.yml`). Measure: every reference to the two names
(scripts, CI, docs, templates, tests, `owned-paths.txt`, the apps' own files on copies of the three);
what `sync.sh` does when an owned file is renamed upstream (a clean rename, a conflict, a stale old
file left behind and still discovered by Compose); what a developer's habits lose (`-f
docker-compose.yml` typed by hand: an error or a silent miss); and whether keeping the old names with
the warning is acceptable instead (how it reads in `verify` and CI logs). Feeds OD2.

**M14 — what the tools say.** Draft outputs of `verify`, `doctor`, `env check` and the deploys for
an app with a layer that adds two services and modifies one: one line per fact, read by the
maintainer. Feeds OD10.

**M15 — the three apps, migrated by hand.** Copies of the three, their override edits moved to a
layer per the leading option of OD1/OD2: `verify` green, the resolved dev `config` equal to today's
except for what the move is meant to change. Feeds OD6 and the upgrade notes.

**M16 — the secrets of the app's services.** `env check` reads the environment of Oliva's services
only (backend, frontend, gateway, realtime). A layer service that needs a secret (the PDF renderer's
API key) declared in the app's `env.manifest`: is it checked at all (missing, placeholder, publicly
known), does a secret of Oliva's reaching it count as a leak, does `env init` generate it. Measured
with a layer service and manifest rows of each kind. Feeds OD10.

**Gate of step 0:** the epic has M1–M17 with results and OD1–OD11 decided with the maintainer, with
reasons. Steps 1–8 below are then confirmed or rewritten.

## Steps (provisional: confirmed or rewritten after step 0)

**Step 1 — the helper.** `oliva_compose_files <stack>` (dev, prod, shared, staging) in `scripts/lib/`
(self-contained: the deploys do not source `lib.sh`), returning Oliva's files plus the layer per
OD1. Every explicit list and every implicit call M1 marked replaced by it; the hermetic harness
excepted and commented.
- Proof: for each stack, the resolved `config` before and after is byte-identical for an app
  with no layer (no behaviour change); every suite green.
- 💥 the drift test: a hand-written `-f docker-compose` in any script turns it red; the helper
  dropping one file for one stack turns that stack's tests red.

**Step 2 — loading the layer.** The layer in every stack through the helper, and in a bare dev
`docker compose` per OD2.
- Proof: a service only in the layer runs in dev (bare `up`), in `verify`'s stacks, in a real
  `deploy.sh` and `deploy-staging.sh` in the simulation; an app with no layer is unchanged.
- 💥 a missing layer file errors nowhere and changes nothing; an invalid layer stops a deploy
  before `down`, naming the file.

**Step 3 — guards for the layer.** The silent cases of M4 become checks (isolation keys, the network
default, published ports on shared infra, image tags) where the agent acts: `verify`, `doctor`, the
deploys before `down`. Modifications of Oliva services per OD3: allowed and announced, or refused
with the way to do it today.
- Proof: each M4 case caught or announced as decided; a clean layer passes silently.
- 💥 each forbidden key alone stops a deploy with the old stack serving; each announcement removed
  turns its test red.

**Step 4 — the override becomes Oliva's.** `owned-paths.txt`; the SHARED note; `sync.sh`'s
`override_notice` replaced by what OD6 decides; `init --backend=custom` writes the layer (OD5)
instead of rewriting the override; the default backend's dev specifics placed per M10.
- Proof: a born default app and a born custom app resolve the same dev `config` as before (custom:
  no PHP mounts on its backend services); a sync of an untouched override is silent.
- 💥 an app's edit to the owned override: `sync.sh` and `doctor` name it (drift), never lose it.

**Step 5 — the migration.** For apps with edits in the override: the extraction (if M9 shows it is
reliable) and/or a labelled action `[merge]` with a guard (override drift) in
`scripts/lib/upgrade-guards.sh`. The upgrade notes say exactly what moves where.
- Proof: copies of the three apps synced to the branch: their edits present in the layer, `verify`
  green, the resolved dev `config` equal to before (M15).
- 💥 an edit the extraction cannot place: the sync stops and names it, nothing dropped.

**Step 6 — CI, verify, doctor, env check.** Per OD9 and OD10: the layer's services built and started
in CI's stacks through the helper; `verify`/`doctor` list the layer's services and the Oliva services
it modifies; `env check` covers the layer's services (their own secrets from the app's manifest, and
leaks of Oliva's secrets into them, per M16).
- Proof: a born app with a layer service in CI (a `workflow_dispatch` run of a copy, or the
  control app extended); `doctor` and `verify` lines as reviewed in M14.
- 💥 a layer service that fails to start: `verify` red naming it; a placeholder in a layer service's
  secret: `env check` red naming it.

**Step 7 — docs.** `docs/oliva/agent-guide.md` (a section: the app's layer, what goes there, what is
forbidden and why, dev-only services, staging, images, examples including the PDF renderer),
`backend-contract.md` ("Your own backend": where the custom dev blocks live now), `UPGRADING.md`
`## 1.14.0` with its labelled actions, `.gitignore`/templates if any, `README.md` if it lists what an
app can change, `docs/roadmap.md` (the slots table), `docs/friction-log.md` (X27 fixed), the epic's
results. Every file `init` writes explains itself (the maintainer's rule).

**Step 8 — the proof and the release.**
- Suites: `tests/app-layer.sh` (static: every stack's resolved `config` with layers that add,
  modify, are missing, invalid; every guard; the drift test), `tests/app-layer-live.sh` (the
  simulation: a PDF-renderer-like service called by the backend in dev, standalone prod, a real
  `deploy.sh` and `deploy-staging.sh`; isolation breaks stopping a deploy before `down`), the sync
  and migration cases in `tests/sync-slot-rule.sh` or a new suite.
- The three apps' copies migrated **by the real path**, the one a real app takes: sync to the new
  version, the extraction or the stop of step 5, then `verify`. Never a hand migration: if the real
  path fails on a copy, that is a bug in Oliva (E8 of phase C as the model).
- The whole battery once on the final code; a CI run on the branch (`workflow_dispatch`); then
  `UPGRADING.md` dated, the `agent-commits.md` entry, `release.sh 1.14.0`; the push is the
  maintainer's call.

**Only on a real host** (no VPS today; recorded for the first real deploy): a layer service with
real traffic behind the shared edge; its image pulled from a registry instead of built on the host.

## Results

(filled during the phase)
