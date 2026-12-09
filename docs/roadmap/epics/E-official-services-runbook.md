# Runbook — scaffolding: slot states, absent slots and official kinds (1.14.2 + 1.15.0)

How to execute [`E-official-services.md`](E-official-services.md), now the scaffolding epic (roadmap item 3).
Written for a session with no memory of the planning, possibly run by a smaller model. The backend-slot
runbooks (phase C, [`E-backend-slot-runbook-c.md`](E-backend-slot-runbook-c.md); phase D,
[`E-backend-slot-runbook-d.md`](E-backend-slot-runbook-d.md)) are the model for method and tone.

Markers: **⚠** a dangerous point · **🔍 re-check** an assumption to measure before acting ·
**💥** a deliberate break that MUST turn red; if it stays green, the step is not done.

**In one line:** an app is born choosing, for every slot but the gateway, one state — Oliva's default, an
official kind (FastAPI first), its own (`custom`) or nothing (`absent`) — and every tool of Oliva (compose,
gateway, guards, env, deps, sync, CI) honours that choice, refuses the combinations that cannot work, and
keeps honouring it on every sync.

**State (2026-12-09):** 1.14.2 released (P1–P3, ledger below); 1.15.0 not started. Decisions OS8–OS17 taken (below; Q1–Q6 answered 2026-12-09). Measurements OM1–OM6 taken
while writing this runbook (below, with results). Next: release **1.14.2** (steps P1–P3), then step 0 of
1.15.0. Branches: `feat/sync-handoff` for 1.14.2, `feat/scaffolding` for 1.15.0, both from `main`.
**Size:** 1.14.2 one or two sessions; 1.15.0 six to ten.

**Read before starting:** the epic (OS1–OS7 and "Phase 0 step 0"), `docs/oliva/backend-contract.md` (whole),
`docs/oliva/agent-guide.md` ("The app's compose layer"), the gotchas #47, #55, #57 of the project memory
(also stated where they apply below), and `docs/friction-log.md` X20, X24, X25, X38.

## What scaffolding is (the maintainer's definition, 2026-12-05)

Oliva offers several services, each replaceable and each able to be absent. Scaffolding is choosing, at
birth, which of them the app integrates and with what: the app is born with what it asked for, and
nothing else. **Absent is part of scaffolding, not a later extra:** the state model is designed with it
from the first line, or every piece built without it gets reworked (the reader, the sync rule, the
compose assembly, every guard).

What exists today: `./oliva init --backend=custom` (phase C) is the first slice; queues, realtime and cron
are runtime profiles (present in every app, switched on in `.env`); the backend, the frontend and the
database cannot be absent.

## Findings that shape the plan (H1–H6, 2026-12-05)

| # | Finding | How it was established |
|---|---|---|
| H1 | **Eight-plus readers of `.oliva-app`, each with its own parser**: `oliva_slot` (`scripts/lib/backend-slot.sh`), two `grep -qx 'backend=custom'` in `./oliva` (doctor), `_cl_app_owned` (`scripts/lib/compose-layout.sh`), `adopt-layout.sh`, and one `case` copied four times in `.github/workflows/ci.yml`. With `backend=fastapi`, doctor would take the app for the default and run `bin/console`; the layout guard would compare `compose/backend/dev.yml` to the default's hash | read |
| H2 | **Every slot decision is `== custom`, which conflates three questions**: is the backend Oliva's PHP (run Doctrine, PHPUnit, composer)? does the app own `backend/` (the slot rule)? is the backend tested from outside (card, conformance)? An official kind answers them differently, so each `== custom` becomes a question about a capability | read |
| H3 | **`deps.sh` ignores the slot.** In an app with `backend=custom`, `deps.sh update` dies with a false message ("constraints without a ceiling") and `audit` reports the composer layer failed. Cause, a class of bug: `die` inside `$(composer_tool_image)` kills only the subshell; `docker run` then runs with an empty image | **measured** on a scratch worktree |
| H4 | **#55: a sync is run by the app's previous `sync.sh`.** The kind rule is code, so its first version would be frozen for the first hop of every app; it already cost a release of its own (1.13.2, X33) and pushed phase D's migration into `init --adopt` | read (epic, memory) |
| H5 | **`release` carries Symfony in `backend/`**: an official kind cannot travel by merge as the default does | read (`release.sh` `cut_release`) |
| H6 | **The roadmap's "born without" against phase D's invariant**: Oliva's compose files are identical in every app and checked by hash; removing blocks per app breaks that. Resolved by OM1–OM4 below: absent = a slot's files are not loaded, not edited | read, then measured |

Also read while planning: duplicate lines in `.oliva-app` are silently resolved (`sed -n '$p'`: the last
wins) — the new reader refuses them. `env_set "$name" "$(generate "$rule")"` in `env.sh` has H3's shape:
if `generate` dies inside the substitution, `env_set` writes an empty value (🔍 P2).

## Decisions taken (do not reopen; the reasons are in the epic)

| # | Decision |
|---|---|
| OS8 | **Kinds travel materialized.** A kind's sources live in Oliva's `main` under `scripts/oliva/kinds/<slot>/<kind>/` (owned, so they reach every app by the normal merge), with a manifest classing every file. Birth copies them into the slot's paths; every sync applies the difference between the kind at the app's previous version and at the new one, file by file, by class. Discarded: one `release` branch per combination (grows as a product, N×M branches nobody tests) and an overlay branch per kind (git's rename detection, #57, measured in phase D). |
| OS9 | **The sync hands off to the destination's engine** (`sync.sh start` only, N13), released alone as **1.14.2** before anything else: from then on every hop runs the code of the version it goes to. |
| OS10 | **Four states per slot, designed together:** `default`, an official kind (by its name, e.g. `fastapi`), `custom`, `absent`. **The gateway is not absentable** (the maintainer, 2026-12-05): it is the only published port and what makes one origin. |
| OS11 | **Build order:** the state model first, then absent for every slot, then kinds (FastAPI). Whether 1.15.0 ships all three or splits is decided by size at the end of phase B, never by cutting the design. |
| OS12 (Q1) | **The scheduler is a slot of its own**, states `default`/`absent`, backend-tied (C3, C7); N11 settles its overlap with `backend/`. Maintainer, 2026-12-09. |
| OS13 (Q2) | **Shared infra is not a birth flag.** It stays a property of the host (its `.env` and the script it runs); "external database/broker" is not a slot state; the roadmap's `--shared-infra` is corrected in phase G. The crossing onto shared infra moves no data today: recorded as T10, owed to the future `oliva-shared-infra` kit, which automates it for an Oliva-based app. Maintainer, 2026-12-09. |
| OS14 (Q3) | **FastAPI v1 supports no joint** (no queue, no realtime publishing, no scheduler); birth refuses those combinations naming the reason and that they are planned. Official kinds are not being polished now. Maintainer, 2026-12-09. |
| OS15 (Q4) | **`./oliva slot` is in scope, restricted, and must read clearly for the user**: `./oliva slot` alone prints every slot, its state, one line of what it means and the states it can move to; a transition first says what it will do (files, variables, services, profile to switch on) and asks; a refusal names the concrete evidence (`src/Message/Foo.php` is routed async in `messenger.yaml`), not the rule number. absent ↔ default for queue, realtime, scheduler and frontend; backend, database and kind changes refused. Maintainer, 2026-12-09. |
| OS16 (Q5) | **FastAPI's docs live at `/api/docs` (schema `/api/openapi.json`), Swagger UI's assets served from the kind's image in dev and staging, docs off in prod (`docs_url=None`); the gateway's CSP is never loosened.** Measured 2026-12-09: FastAPI 0.115 loads `swagger-ui-bundle.js`/`.css` from `cdn.jsdelivr.net` and its favicon from `fastapi.tiangolo.com` (both outside `'self'`); the three files of `swagger-ui-dist@5` weigh 1.9 MB against 118 MB for `python:3.13-slim` (≈1.6 %, the maintainer's threshold for "relatively little"). Staging cannot end up calling production through the docs: the served schema has no `servers` (or a relative one, `[{"url": "/api"}]` with `root_path`, measured from a staging host), so "Try it out" calls the page's own origin. Rule for the kind: never an absolute URL in `servers`, never one read from a variable staging could inherit from `.env`. 🔍 OM12 still measures the blank page in a browser behind the gateway. |
| OS17 (Q6) | **1.15.0 bumps `compose_layout`, written by the 1.15.0 engine during the sync** (reached through OS9), which also renders `state.yml`. Not bumping would leave the guard saying "adopted" on an app that never crossed (a silent green) and lose the only signal that tells crossed apps from the rest. Plus N14. Maintainer, 2026-12-09. |
| OS18 (Q7) | **With queue, realtime or scheduler absent, the default backend keeps its joint code** (AMQP transports, Mercure bundle, supercronic), inert: its files stay identical in every default app (owned hash, 3-way, drift); the absent slot's services, images, ports, secrets and directories go. Revisit when a backend kind makes the joints per state. Maintainer, 2026-12-09. |

## The questions behind OS12–OS17 (answered 2026-12-09; kept for their origin)

Asked on 2026-12-05 while this runbook was written; answered by the maintainer on 2026-12-09 (see
"Decisions"). Kept because each one says **where it came from**
(what in the code or in the discussion raised it), **what it blocks**, and the recommendation with its
reason.

**Q1 — Is the scheduler a slot of its own (states `default`/`absent`)?**
- *Where it came from:* the maintainer's definition of scaffolding ("several services, all replaceable, all
  able to be absent") against the code: `scripts/oliva/slot-services.txt` puts `scheduler` inside the
  **backend** slot (it runs the backend image), while the roadmap's role table lists Scheduler as a role of
  its own. Today it is only "off" through the `cron` profile, never absent.
- *What it blocks:* the state model's slot list (phase A), the slot paths (N11: its crontab
  `backend/scheduler/` lies inside `backend/`), rule C7, and the scaffold's birth flags (B6).
- *Recommendation:* yes, a slot with `default`/`absent`, backend-tied (C3, C7). Its service needs the backend
  image, so it behaves as a joint of backend ∧ scheduler; the overlap of paths is settled by "the longest
  path wins" (N11).

**Q2 — Is shared infra a birth flag (`--shared-infra`), as the roadmap's item 3 lists?**
- *Where it came from:* the roadmap names `--shared-infra` among the scaffolding flags; but the code makes it
  a property of the **host**: `scripts/deploy.sh` always deploys on shared infra (gotcha #59), the same app
  can run standalone on one machine and on shared infra on another, and `compose.shared-infra.yml` is a
  topology overlay, not code the app carries.
- *What it blocks:* the list of birth flags (B6), the combination rules (a flag at birth would need rules
  against hosts it does not know), and the docs step (the roadmap sentence).
- *Recommendation:* no. It stays a deploy topology chosen per host; the roadmap's `--shared-infra` is corrected
  in phase G. "External database/broker" is therefore not a slot state either.

**Q3 — Which joints does FastAPI v1 support (queue, realtime publishing, scheduler)?**
- *Where it came from:* OS4 (2026-11-27) said an official kind's first version has no queues, but said nothing
  of realtime or cron. The combination rules (C5–C7) need each backend state to declare what it supports, and
  each yes means a consumer, relay or crontab runner inside the kind's image, all to be built and proven.
- *What it blocks:* rules C5–C7 for `fastapi`, the kind's manifest (C1: supported joints), phase D's size.
- *Recommendation:* none in v1 (no queue, no realtime publishing, no scheduler). The kind declares them `no`;
  birth refuses those combinations naming the reason and that they are planned (OS4 already records queues as
  owed). Keeps v1 provable; each joint arrives later with its own control.

**Q4 — Is changing a slot's state after birth (`./oliva slot <slot> <state>`) in scope?**
- *Where it came from:* the use cases of the QA pass: a programmer (or their agent) born without queues who
  later needs them. With absent at birth and no way back, absent becomes a trap: the only path would be a new
  app, or copying Oliva's files by hand (drift, and the sync then fights them).
- *What it blocks:* phase F exists or not; the rules engine must then serve both birth and transitions (A3).
- *Recommendation:* yes, restricted. absent ↔ default for queue, realtime, scheduler and frontend, guarded
  (default → absent refused on evidence of use: async routes, Mercure references, app edits in the slot's
  paths). Backend, database and kind changes refused: the schema and the data belong to the backend
  (E-backend-slot Q1), the same reason `custom` is a birth choice.

**Q5 — FastAPI's interactive docs (`/api/docs`) against the gateway's CSP.**
- *Where it came from:* reading `gateway/Caddyfile` for how FastAPI fits behind it: the gateway forwards the
  full path (so FastAPI's docs must live under `/api`), and its CSP is `script-src 'self'`, which blocks the
  Swagger UI scripts FastAPI loads from a CDN by default. The page would load blank, silently (inferred; OM12
  measures it).
- *What it blocks:* phase D's docs setting, and whether the CSP or the kind adapts.
- *Recommendation:* the kind serves Swagger UI's assets from its own image in dev and staging (same origin, the
  CSP untouched), and turns the docs off in prod. Never loosen the gateway's CSP for it.

**Q6 — Does 1.15.0 bump the compose layout marker (`compose_layout=1.14.0`)?**
- *Where it came from:* `scripts/lib/compose-layout.sh` checks `compose_layout=$OLIVA_COMPOSE_LAYOUT` by exact
  equality, and 1.15.0 changes the layout (every stack split by slot, joints, `compose/state.yml`). In 1.14.0
  the crossing needed a manual `./oliva init --adopt` because the sync of that hop was the old version's (#55).
- *What it blocks:* phase B's migration path for the existing apps (finanzas-ong, crypto-pulse, viri-engine)
  and the `UPGRADING.md` 1.15.0 entry.
- *Recommendation:* yes, bump it, and let the 1.15.0 engine (reached through OS9's hand-off) render
  `state.yml` and write the new line during the sync. No manual step for any app; OM11 proves it on the three
  apps' copies.

## Vocabulary

- **Slot:** a role (backend, frontend, database, queue, realtime, scheduler, gateway).
- **State:** what fills a slot in this app: `default`, a kind name, `custom`, `absent`. Stored in `.oliva-app`
  as `<slot>=<state>`; **no line = default** (every existing app keeps working unchanged).
- **Kind:** an implementation of a slot packaged as a unit: its files (each classed), its contract met, its
  dependency net, its control in CI. `default` is Oliva's kind delivered by the merge, as today; official kinds
  are materialized (OS8); `custom` is the app's.
- **Tier:** how much net Oliva stands behind: default (all), official (contract + security net + control in CI),
  custom (contract from outside).
- **Joint:** a service that exists only when two slots are present: `migrate` (backend ∧ database), `worker`
  (backend ∧ queue), `realtime-relay` (backend ∧ realtime, when the kind publishes through the bus), and the
  dependency edges `scheduler → database`, `worker → rabbitmq`, and every `→ migrate` edge (`backend`,
  `worker`, `scheduler`, `realtime-relay`): with no database there is no `migrate`, and an edge to it alone makes
  the project invalid (OM2).
- **Manifest classes** of a kind's files: `owned` (overwritten; an app edit is drift), `shared` (3-way),
  `app` (seeded once), `lock` (regenerated by `sync.sh locks`, never merged: composer.lock's rule).
- **State file:** `compose/state.yml`, rendered from the marker, the only thing a bare `docker compose`
  reads to know what is present (below).

## The state model

| Slot | States | Paths it owns (slot-paths.txt) | Note |
|---|---|---|---|
| backend | default, fastapi, custom, absent | `backend/`, `docs/examples/`, `compose/backend/` | absent takes its joints with it |
| frontend | default, custom, absent | `frontend/`, `compose/frontend/`, `.env.frontend` (OM13) | frontend kinds later (OS7) |
| database | default, absent | `compose/database/` | "external" stays a topology (Q2) |
| queue | default, absent | `compose/queue/` | |
| realtime | default, absent | `realtime/`, `compose/realtime/` | |
| scheduler (Q1) | default, absent | `backend/scheduler/` (crontab) | built from the backend image |
| gateway | default | — | not absentable (OS10) |

🔍 Step 0 confirms each path list against the tree (an absent slot whose paths miss a file leaves that file
synced forever; one that lists too much deletes the app's work).

### Combinations (the rules birth, `./oliva slot` and every check enforce)

Each rule has a reason and a message that names the fix. A combination is checked **at birth** (refused, nothing
written), **on a transition** (refused) and **on every `verify`, `doctor` and deploy** (a hand-edited marker).

| # | Rule | Why |
|---|---|---|
| C1 | `gateway` is never absent | OS10 |
| C2 | backend and frontend not both absent | nothing would answer behind the gateway |
| C3 | backend absent ⇒ database, queue, realtime, scheduler absent | they are backend-tied: nothing would use them (contract, "Backend-tied slots") |
| C4 | database absent ⇒ the backend's state declares it needs no database | `default` needs one (Doctrine, the realtime transport); `fastapi` v1 needs one; `custom` says so in its card |
| C5 | queue present ⇒ the backend's state supports queues | `default` yes; `fastapi` v1 no (Q3); `custom` per its card's `Uses queues` |
| C6 | realtime present with a bus-publishing backend ⇒ database present | the default's realtime transport is Doctrine (`messenger_messages`) |
| C7 | scheduler present ⇒ the backend's state supports it | `default` yes (supercronic in the image); `fastapi` v1 no; `custom` per `Runs scheduled tasks` |
| C8 | `--demo` ⇒ backend default, frontend default, realtime present | the demo publishes from the default's PHP to the hub and shows it in the default frontend |
| C9 | `custom` and an official kind are never both on one slot; a kind name must exist in `scripts/oliva/kinds/<slot>/` | one state per slot; unknown names are an error that lists the known ones (read from data, never from code) |
| C10 | a duplicate `<slot>=` line, or a slot name Oliva does not know, is an error | today the last line silently wins |

The rules live as **data** (`scripts/oliva/slot-rules.txt`) read by one engine, so a later version adds a kind or
a rule without new code in an old reader (#55's lesson, even with OS9).

## Measurements taken while writing this runbook (OM1–OM6, 2026-12-05)

Compose 2.26.0 (Oliva's minimum) and git 2.43, in a scratch directory; probes to be kept in step 0 as
`tests/scaffolding/compose-probe.sh` and `tests/scaffolding/merge-probe.sh`.

| # | Question | Result |
|---|---|---|
| OM1 | Does `include:` interpolate a variable in its path? | **yes**, from the shell and from `.env` (`parts/${B_FILE:-b}.yml`). Not used: it would put the slot state in `.env`, untracked, drifting from the marker |
| OM2 | A `depends_on` on a service that is not defined | **the whole project is invalid** (`service "b" depends on undefined service "a"`). `depends_on: {a: {required: false}}` does **not** save it (OM3b). Cross-slot edges must live in joint files, loaded only when both ends exist |
| OM3 | Nested include (a tracked selector file that itself includes) | **works** with a bare `docker compose` and with `-f`. ⚠ **Paths in a nested include resolve against the including file's directory.** A path written relative to the project root worked only while the cwd was the root (M3d) and failed from another cwd (M3g, M3h). Rule: every include path relative to the file that holds it, tested from a foreign cwd |
| OM4 | A profile-gated service depending on an undefined one | fine while its profile is off; **invalid with the profile on, and with `--profile '*'`**, which every `down*.sh`/`deploy*.sh` uses. So the queue absent with `worker` still defined would break every deploy: `worker` must be a joint |
| OM5 | `git merge-file` in place | keeps the **current** file's mode: a mode change made by Oliva would not propagate. The engine sets the mode from the manifest/ref explicitly |
| OM6 | A conflict seeded in the index (`update-index --index-info`, stages 1/2/3) | git shows `UU`, refuses the commit, `rerere` records the preimage and the resolution: the kind rule's conflicts behave like git's own. 🔍 Not measured: rerere **replaying** it on the next sync (OM10) |

Cross-slot edges today (measured with `config --format json`, every profile): `migrate → database`,
`scheduler → database`, `worker → rabbitmq`; inside the backend slot: `backend, worker, scheduler,
realtime-relay → migrate`, `worker, realtime-relay → backend`. Gateway and frontend depend on nothing.

## The compose assembly with absent slots (the design OM1–OM4 point to)

- Every Oliva compose file splits by slot for **every** stack, as dev already is:
  `compose/<slot>/{base,prod,staging,shared,dev}.yml` (only those a slot needs), and joints in
  `compose/joints/<joint>/<stack>.yml`. Each file holds only its own services (phase D's R2); a joint file
  holds the joint service, or the dependency edge it adds to a service of its slot (compose merges
  `depends_on` additively: 🔍 OM8). Every file stays Oliva's, identical in every app, hash-checked.
- **The marker is the single source of truth.** `scripts/lib/compose-files.sh` builds every stack's list from
  it (base of each present slot, then joints whose ends are present, then `compose.app.yml`).
- **A bare `docker compose`** reads `compose.yaml` (Oliva's, identical), which includes one file,
  `compose/state.yml`: the app's, **rendered** from the marker by the engine (birth, transitions, sync), listing
  the dev files of the present slots and joints, paths relative to itself (OM3). ⚠ The epic of phase D warned
  that a tracked rendered file drifts and gets regenerated by the previous version's generator; OS9 removes
  the second half, and a guard removes the first: `compose-layout` is red when `state.yml` differs from
  the rendering of the marker, naming the fix.
- **Discarded:** absent by an inert profile (shared infra's trick). Services stay defined, so absent would be
  "present but never started": the opposite of the definition above, and `--profile '*'` activates them.

## New risks found while writing (N1–N10)

| # | Risk | Where it is handled |
|---|---|---|
| N1 | The hand-off engine reading the app's old copies of data relative to the cwd: `project_paths`, `OLIVA_SLOT_PATHS`, `OLIVA_SLOT_SERVICES`, `owned-paths.txt`'s fallback, `unbound-constraints.php` (read in `lib.sh`, `sync.sh`, `backend-slot.sh`) | P1, a test with old data in the tree different from the ref's |
| N2 | The hand-off engine's temporary directory cleaned by a trap that removes `$(dirname "$0")`: in a normal run that is `scripts/oliva/` | P1: the trap removes only the directory named by the hand-off variable, and only under the temp root; 💥 |
| N3 | The pre-hand-off code grows: whatever runs before the `exec` is frozen forever in every app | P1: the pre-hand-off part is fetch, locate, exec, and nothing else, with a size test |
| N4 | `compose.app.yml` adding a key to a service of an absent slot (`backend: depends_on: pdf`) creates a half-defined service | B: the layer guard refuses it, naming the absent slot |
| N5 | An absent slot's variables: `env init` generating secrets nobody uses, `env check` erroring on them, `.env.backend` defaults pointing at absent services (`MERCURE_URL`, `RABBITMQ_DSN`) | B: the manifest skips absent slots (the mechanism `OLIVA_MANIFEST_SKIP_SLOTS` exists for custom) |
| N6 | A hand-edited marker (`backend=fastapi` in a Symfony app) | C: a fingerprint check — the slot's owned files must match the kind the marker names, else red with "the marker says X, the files are Y" |
| N7 | `uv.lock`/`composer.lock` treated as shared and 3-way merged | C: the `lock` class, never merged |
| N8 | `release.sh` shipping a kind whose lock has known advisories (today it audits only composer) | E: the release audits every official kind's lock |
| N9 | A rendered `state.yml` regenerated by an older engine after a transition by a newer one | OS9 + the `compose-layout` guard on the rendering |
| N10 | The gateway routing to an absent backend or frontend: 502 where nothing should answer (and "absent must be silent") | B: OM7 decides how the gateway learns the states; an absent route answers 404 (JSON on `/api*`) |
| N11 | Overlapping slot paths: the scheduler's `backend/scheduler/` lies inside the backend's `backend/`. Which rule wins when the backend is default and the scheduler absent (or the backend custom and the scheduler default)? | A: the longest path wins, written in the reader and tested both ways; step 0 checks no other overlap exists |
| N12 | `init` without `--demo` renders `frontend/index.html`, `main.js`, `style.css` from templates: with the frontend absent it would recreate the slot it just removed | B6: the demo removal and the templates are the frontend-default branch only; 💥 a birth with the frontend absent has no `frontend/` path |
| N13 | Hand-off on `check` would run upstream code from a read-only command that `doctor` calls at every session start | P1: hand-off on `start` only; `check` stays the app's own (a mis-parsed note there is cosmetic, a merge is not) |
| N14 | **An app that jumps past 1.14.2 never hands off.** `sync.sh start` merges `oliva-upstream/release` by default (the tip, whatever version it is), and the engine that runs is the app's own: an app still on 1.14.0/1.14.1 (the three real apps today) syncing once `release` is 1.15.0 is merged by its old engine; nothing renders `state.yml` or writes the layout line, the 1.14.0 `init --adopt` story again. Found 2026-12-09 reading `cmd_start` (`ref="${1:-$UP}"`) | 1.15.0: the `compose-layout` guard detects "1.15.0 files, no rendered `state.yml`/old layout line" and names the fix (one command that renders and writes, run by the new code already in the tree); `UPGRADING.md` 1.15.0 says to sync to `v1.14.2` first (`sync.sh start v1.14.2`); 💥 in OM11: an app copy on 1.14.1 synced straight to 1.15.0 → red with that fix, then green after it |
| N15 | **A slot turned absent leaves its containers running under a plain `docker compose up -d`** (only a warning: "Found orphan containers"), and its named volume behind. Measured in OM8 with the queue. The deploys and `down*.sh` already run `down --profile '*' --remove-orphans` (measured: removes it) | F: `./oliva slot <slot> absent` stops and removes the slot's containers itself and says what volume it leaves and how to delete it; `doctor` reports running orphan containers of the project, naming the fix; 💥 a transition then a plain `up -d`: doctor red |

## Method (every step)

1. One commit per step on the step's branch, its proof in the message. A step is done when its proof and
   **every 💥 of the step** ran, each alone, restored after, and each failed **for the reason expected** (a 💥
   that turns red for another reason is not proof).
2. **Never touch the real apps.** Copies in the session's scratch directory, **named differently from the app**
   (X25). Deploys only in the shared-infra simulation (⚠ `deploy.sh` deletes `*.md` and `docs/` of the
   checkout it runs in: never in `~/oliva`).
3. **The real path (#47):** births from a `release` cut of the branch (the `cutapp` pattern in `tests/*.sh`),
   syncs through `sync.sh start`, deploys through `deploy*.sh`. A unit test alone never closes a step.
4. Every guard: acts where the agent acts (`doctor`, `verify`, the deploys before `down`), names the fix, costs
   nothing when it does not apply, and **fails on what it cannot read** instead of passing.
5. Compose behaviour a step relies on goes into `tests/compose-semantics-probe.sh` first, run on 2.26.0 and
   on the runner's Compose.
6. Separate measured from inferred in every commit message and in the ledger.
7. Before each release: the whole battery once on the final code, CI on the branch (`workflow_dispatch`), the
   three apps' copies synced by the real path (from their current version), `./oliva verify` green.

## Sensitive points: where something can fail silently, and what makes it blow up

| Point | Silent failure it could hide | 💥 that must turn red | Step |
|---|---|---|---|
| Hand-off happens | the old engine still merging | an app on 1.14.2 syncing to a synthetic 1.14.3 whose engine writes a trace: trace present; hand-off removed → trace absent | P1 |
| Hand-off reads the ref's data (N1) | old `slot-paths.txt` deciding | the app's tree carries a `slot-paths.txt` different from the ref's: the ref's wins | P1 |
| Hand-off cleanup (N2) | `scripts/oliva/` deleted by a trap | a normal (not handed-off) run with the trap armed: tree intact | P1 |
| Hand-off scope | an arbitrary ref executing before the merge | a ref not from `oliva-upstream`: announced; a ref older than the app: no hand-off; `doctor` (→ `sync.sh check`) with the app behind: no temp dir created, nothing of the ref executed (N13) | P1 |
| Overlapping paths (N11) | the scheduler's crontab synced or deleted by the wrong rule | backend default + scheduler absent, and backend custom + scheduler default: `backend/scheduler/` follows the scheduler's state both times | A |
| Hand-off interrupted | half a merge, temp dir left | SIGINT/SIGTERM at each phase: same result as before the run, no temp dir | P1 |
| deps by state (H3) | a false "constraints" error, or composer run on nothing | `deps.sh update/audit/report` in a custom app: composer layer `SKIP (custom)`, rc 0 | P2 |
| `die` in `$(…)` | a step continuing with an empty value | each function that dies, called inside a substitution: the caller stops | P2 |
| One reader (H1) | a tool with its own parser | grep test: no `.oliva-app` parsing outside the reader (CI included) | A |
| Capabilities (H2) | `== custom` deciding for a kind | grep test: no `== custom`/`!= default` outside the reader; each capability tested per state | A |
| Marker (C9, C10) | a typo taken as default | `backend=fastapl`, duplicate lines, an unknown slot: red in doctor, verify, deploy, CI | A |
| Rules as data | an old reader deciding by code | the rule file read from the ref by the engine in the test | A |
| No behaviour change | an existing app's stacks differing after 1.15.0 | the three apps' copies: `config` of dev, prod, shared, staging identical before/after | A, B |
| Joints (OM2, OM4) | a deploy broken by `--profile '*'` | queue absent: `deploy.sh` and `down.sh` with every profile; worker not defined | B |
| Include paths (OM3) | the bare command working only from the root | a bare `docker compose config` run from `backend/` and from `/`: same services | B |
| `state.yml` drift (N9) | a hand edit loading a slot the marker says is absent | edit it: `compose-layout` red in doctor, verify, deploy | B |
| Gateway (N10) | 502 for an absent slot, or a route to nothing | backend absent: `/api/x` → 404 JSON; frontend absent: `/` → 404; `/gateway-health` 200 | B |
| Env (N5) | a secret generated or demanded for an absent slot | realtime absent: no Mercure key generated, `env check` silent about it | B |
| Layer (N4) | a half-defined service | `backend:` block in `compose.app.yml` with backend absent: refused | B |
| Guards on absent | a guard running against a missing service | every guard and verify step with each slot absent: silent, green | B |
| Births (C1–C10) | an invalid app born | each invalid combination: refused, nothing written, message names the rule | B |
| Kind paths | a kind writing outside its slot | a manifest line `owned x compose/frontend/dev.yml` in a backend kind: refused at load | C |
| Classes | an app's edit lost | owned edited by the app → conflict (never theirs blindly); shared both sides → merged; app → untouched; lock → regenerated | C |
| Renames by manifest (#57) | an edit carried to the wrong file | Oliva renames an owned file with 70 % similar content: the app's edit stays a conflict on the old path | C |
| Mode (OM5) | a hook losing `+x` | Oliva makes a kind file executable: executable after sync | C |
| rerere (OM6) | a resolution asked twice | a conflict resolved in sync N replays in sync N+1 | C |
| Fingerprint (N6) | a lie in the marker | marker `backend=fastapi` over the default's files: red, names both | C |
| Contract (FastAPI) | a kind that passes its own tests but not Oliva's | `./oliva conformance` on prod and staging: every K and D; each 💥 of phase D | D |
| Test database | `oliva-test` wiping the dev database | `DATABASE_URL` of dev given to `oliva-test`: refuses, data intact | D |
| Seed in prod | a seed reachable in production | `find /` in the prod image: no seed code, no `oliva-seed` | D |
| Proxies | `--forwarded-allow-ips="*"` | D1 with a spoofed `X-Forwarded-For` from a non-gateway peer: not taken | D |
| Kind net | a CVE in the kind's lock unseen | a lock pinned to a version with a known advisory: `deps.sh audit` red, `release.sh` refuses | E |
| Runtime | Python behind its patch line, invisible to Trivy | a pinned image one patch behind: `deps.sh audit` red | E |
| Transitions | absent → default bringing a stale copy; default → absent deleting work | add queue later: same files as a born-with app; remove frontend with app edits: refused | F |
| CI | a kind or an absent combination never built | job per kind and per combination class: red on each negative | G |

## Release 1.14.2 — the hand-off (alone, by #55)

**P1 — the sync engine hands off to the destination's.**
- `sync.sh start` (the old engine; never `check`, N13) does only this before the exec (N3): fetch the ref, check that the ref
  carries `scripts/oliva/sync-engine.version` (the hand-off protocol, an integer), extract the ref's
  `scripts/oliva/` and `scripts/lib/` with `git archive` into a temp directory, and `exec` its `sync.sh` with the
  same arguments, the app's root as cwd, and `OLIVA_SYNC_HANDED_OFF=<temp dir>` plus the old version.
- No hand-off when: the variable is already set (no chain); the ref's version is not newer than the app's; the
  ref has no protocol file (an older Oliva: the old behaviour, said out loud); the protocol integer is one the
  old engine does not know (stop: "this Oliva needs a newer sync, run …").
- The new engine: reads every data file from the ref or from its own directory, never from the app's tree (N1);
  removes its temp directory on exit only when it is the one named by the variable and lives under the temp root
  (N2); a ref not from `oliva-upstream` is announced.
- 🔍 first: list every relative read in `scripts/oliva/*.sh` and `scripts/lib/*.sh` (start from N1's list).
- Proof: the 💥 rows "Hand-off …" above; a sync of each of the three apps' copies to a synthetic next version.

**P2 — `deps.sh` by slot state, and the `die`-in-substitution class.**
- `deps.sh due/report/update/audit/scan-images`: the composer, PHP-runtime and FrankenPHP layers run for
  `backend=default` only; `custom` says `SKIP (backend=custom: outside Oliva's net)` once per layer; rc reflects
  only what ran. (The frontend gets the same treatment in 1.15.0, when it can stop being Oliva's.)
- Every function that can `die` and is called inside `$(…)` (found so far: `composer_tool_image`,
  `backend_base_image`'s callers, `generate` in `env.sh`): the caller checks the substitution's status, or the
  function moves out of a substitution. 🔍 whether `generate` is reachable with a bad rule today.
- Proof: H3 reproduced, then green; 💥 each such function made to die: the caller stops with its message.

**P3 — release.** `UPGRADING.md` 1.14.2: one action-free note (the next syncs run the destination's engine).
Release, the three apps' copies synced from 1.14.1 to 1.14.2 and then to a synthetic 1.14.3: the second hop
handed off.

## Release 1.15.0

### Step 0 — measurements (before any code)

| # | Question | How |
|---|---|---|
| OM7 | How the gateway learns which slots are present, identically in the bare command and the tools | candidates on Caddy 2.11.9: an `import` whose path takes an environment placeholder set by `state.yml`/the tools; a kind-materialized snippet in `gateway/app.d/` (check its order against `@backend`); answering by runtime resolution. Choose the one with one source (the marker) and no 502 |
| OM8 | The split per slot and the joints | prototype every stack for an all-default app: `config` identical to 1.14.1's (the no-change proof); then every valid combination of C1–C10's matrix; `depends_on` added by a joint file merges additively; `down --profile '*' --remove-orphans` with each slot absent |
| OM9 | OM1–OM8 on the runner's Compose | the probe in CI |
| OM10 | The kind rule on git | a prototype over two syncs: every class, a rename and a delete by manifest, mode, CRLF, a binary, a shared file the app deleted, conflicts seeded and **replayed by rerere** |
| OM11 | The hand-off from 1.14.2 into a 1.15.0 engine that renders `state.yml` and bumps the layout line (Q6) | the three apps' copies |
| OM12 | FastAPI's stack choices against the contract | uvicorn: SIGTERM and draining (K7, D2) with one and several workers, `--forwarded-allow-ips` with a CIDR (D1); Alembic: two runs at once without and with an advisory lock (K4), fail-fast on a wrong password (K5); the plain `postgresql://` URL translated inside the kind (K8); the trusted-hosts regex (`env check` validates it as PCRE; Python's `re` differs); Swagger UI under the CSP (Q5); does Trivy see the interpreter of the official Python image (PHP's lesson: compiled from source, invisible); `pip-audit` against `uv`'s own audit; `uv lock` replaying only the packages Oliva bumped (composer's `locks` replay) |
| OM13 | Which files each absent slot removes, per slot (the 🔍 of the state model) | a birth with each slot absent: `git ls-files` diffed against what the slot's paths should cover |

**Results so far** (each row: what was run, what it showed; measured unless marked).

- **OM13 (2026-12-09)**, on the tree of `release` at v1.14.2 (188 files): per slot, the files that exist only
  for it, and the files outside its paths that name it.
  - Only for the slot: frontend 16 (`frontend/`, `compose/frontend/dev.yml`) **plus `.env.frontend`, a root
    file read only by the frontend container, outside every slot path** (left out, an app without a frontend
    would sync it forever: added to the frontend's paths above); realtime 4 (`realtime/` and its compose
    file); database, queue and scheduler one each (`compose/<slot>/dev.yml`, `backend/scheduler/crontab`).
  - Naming the slot from outside, three groups: Oliva's compose files (OM8's split), the scripts (guards,
    env, deps, verify: B4, B5) and **the default backend's own files** (`messenger.yaml` with three AMQP
    transports on `RABBITMQ_DSN`, the Mercure bundle and `mercure.yaml`, `consume-messages.sh`,
    `realtime-relay.sh`, supercronic in the Dockerfile, examples in `docs/examples/`). They belong to the
    backend slot and are identical in every default app.
  - **The default backend already boots without the queue, the hub and cron**: today they are opt-in
    profiles and `./oliva verify` is green with them off (the AMQP DSN is lazy: nothing connects at boot).
    So for queue, realtime and scheduler, absent needs no edit of the backend's files: the slot's services
    are not loaded, its paths are removed, its variables are skipped (N5). The backend's joint code stays,
    inert (Q7).
  - The manifest's slots are right for every declared variable (`MERCURE_*` realtime, `POSTGRES_*` and
    `DATABASE_URL` database, `RABBITMQ_*` queue).
  - Seen, recorded in the friction log (S4), not acted on: `backend/frankenphp/docker-configs/` is referenced
    by nothing since the first commit; six `CADDY_MERCURE_*`/`MERCURE_*` variables of `.env.example` are read
    by no service (only that dead directory, docs, and `layer-data.txt`'s reserved names): leftovers of the
    hub inside the backend before 1.10.0.

- **OM8 (2026-12-09)**, probe `tests/scaffolding/om8/run.sh` (no containers; reruns everything below).
  `split.py` splits Oliva's files by text (comments and the anchor kept) into `compose/<slot>/<level>.yml`,
  `compose/joints/<a>+<b>/<level>.yml` and a **root `compose.base.yml` holding the gateway and the networks**
  (37 files from 10). Owners: backend = migrate, backend, realtime-relay (the relay has no edge to `realtime`
  and also serves an external hub); scheduler = scheduler (OS12); worker = joint backend+queue; the edges
  `migrate→database` and `scheduler→database` (dev) = joints backend+database and scheduler+database.
  - **Identity:** for an all-default app, `config` (JSON, sorted, normalized for the directory) is identical
    to 1.14.2's on prod, shared and staging, with every profile and with the default ones; dev through a
    rendered `compose/state.yml` included by `compose.yaml` is identical too, from the root, from `backend/`
    and from `/` with `--project-directory`. (Dev loaded with `-f` instead shows the top-level
    `x-backend-build` extension the include hides: no service differs.) A joint's `depends_on` merges into
    the service additively, condition kept (the `migrate→database` edge reappears identical).
  - **Matrix:** 33 combinations (backend present: database, queue, realtime, scheduler, frontend each present
    or absent; and backend absent with frontend only) × 4 stacks: every one resolves with `--profile '*'`,
    no service of an absent slot is defined, `worker` goes with the queue or the backend.
  - 💥 `worker` in the backend slot with the queue absent → `service "worker" depends on undefined service
    "rabbitmq"` (OM4); the `migrate→database` edge left in `migrate` with the database absent → `depends on
    undefined service "database"` (OM2). Both red for their reason.
  - **Orphans, with containers** (project of its own, pulled images only): queue present, then absent:
    a plain `docker compose up -d` **leaves the rabbitmq container running** with only a warning ("Found
    orphan containers"); the deploys' and `down.sh`'s `down --profile '*' --remove-orphans` removes it; the
    slot's named volume survives (`rabbitmq_data`, as `db_data` would) → **N15**.
  - Design facts for phase B: (1) the first file of every stack must sit at the root (with `-f` the project
    directory, hence relative paths and the project name, come from it; with `include` the paths resolve
    against the first file of the list) — the gateway, never absent, is that file; (2) the `x-backend-build`
    anchor is file-local, so it is copied into backend, scheduler and backend+queue's base files: three
    copies that must stay equal (a check, or compose's `extends`, decided in B1); (3) shared and staging need
    no `!override` for the database edge any more: the joint is simply not loaded where the topology says so
    — but in 1.15.0 keep today's overlay semantics and only move the blocks, to keep the identity proof.

- **OM7 (2026-12-09)**, probe `tests/scaffolding/om7/run.sh` (Caddy 2.11.9, live, stub upstreams). Chosen:
  **A, an `import` whose path takes the slot's state**: `import /etc/caddy/slots/backend.{$OLIVA_GATEWAY_BACKEND:absent}.caddy`
  (same for realtime and frontend), with `slots/<slot>.present.caddy` (today's route) and
  `slots/<slot>.absent.caddy` (404; JSON on `/api*` and `/health`).
  - Present: today's answers. Backend and realtime absent: 404, **even with a stray backend container still
    running** (N15); frontend absent: `/` 404. No 502 where nothing should answer (N10).
  - 💥 a typo in the state (`presnt`) or an empty value: **the gateway refuses to start** and names the file
    (`File to import not found: /etc/caddy/slots/backend.presnt.caddy`); `up --wait` fails. Caddy's
    `{$VAR:default}` applies only when the variable is unset, never when it is empty.
  - Rejected, measured: **B** (an absent snippet in `app.d/`): it is imported after `@backend`, named
    matchers keep their order, so it never matches (with no backend: 502); and it is a second source written
    into the app's directory. **C** (a runtime `expression` on `{env.…}`, one file): 💥 a typo is silently
    "absent" — a failure that makes no noise.
  - **One source:** the variable is set by the compose files themselves. The root base sets
    `OLIVA_GATEWAY_BACKEND: absent${GATEWAY_BACKEND_UPSTREAM:+-external}`; `compose/backend/base.yml` adds
    `gateway: environment: OLIVA_GATEWAY_BACKEND: present`. Measured on OM8's split tree: present on the four
    stacks with the slot loaded, `absent` without it, `absent-external` without it and with the knob set; the
    bare `docker compose` (through `state.yml`) gives the same, and dropping the slot from `state.yml` turns
    it `absent`. So the gateway follows whatever loads the slot: the marker, rendered.
  - **An absent slot with its knob pointing out** (`absent-external`, `slots/backend.absent-external.caddy` =
    the present route): proxied to the knob. This is the frontend-only app talking to an API elsewhere.
  - For B2: the `slots/` directory is baked into the gateway image and bind-mounted in dev like `Caddyfile`;
    staging reads `STAGING_GATEWAY_*`, so staging's base line uses that name (X26 kept); the `@backend`
    matcher stays duplicated in `handle_errors` (absent never reaches it: 404 is not an error status).

- **OM10 (2026-12-09)**, probe `tests/scaffolding/om10/run.sh` (no containers): a prototype of the kind rule
  (`kindrule.py`, ~140 lines, not the product) over two syncs of a test kind, v1 → v2 → v3, on an app that
  edited, deleted and re-encoded its copy; git 2.43.
  - Held: owned untouched → updated; mode 644 → 755 applied and in the index (OM5); shared with edits apart →
    merged; shared on the same line → `UU` with markers; app class untouched although the kind changed it;
    rename by manifest → `git mv` plus the 3-way, **the app's edit carried to the new path**; delete by
    manifest → deleted, or `UD` when the app edited it; a shared file the app deleted → `DU` if the kind
    changed it, silent if not; lock → left to `sync.sh locks`; owned binary → replaced; shared binary edited by
    both → conflict, the app's bytes in the tree; new owned and new app files → materialized; git refuses the
    commit while any remains. Second sync on top of the resolution: no conflict again, the resolution kept,
    deleted and renamed files not resurrected.
  - **rerere replays**: the same sync redone from the app's pre-sync commit gets both text resolutions back,
    still `UU` until `git add` (shown, never committed for you). rerere records **only conflicts with
    markers**: binary, delete/modify and a clean-but-seeded merge are not recorded (2 of 6 here); the engine
    must not promise more.
  - **Three rules the prototype had wrong, found by running it** (each kept as a 💥 that turns red without it):
    (1) **EOL**: a copy the app re-encoded CRLF against an LF change in the kind is one whole-file conflict;
    merging on LF and restoring CRLF merges it, every line kept CRLF. (2) **A `renamed` line applies to one
    hop**: left in the next version's manifest (the natural thing), it made the next sync overwrite the app's
    file with the kind's and fail on `git rm`; the rule: only when the old path is in the previous manifest
    and the new one is not (C1 also lints stale lines). (3) **Owned edited by the app, unchanged in the kind**:
    left alone (drift for C4 to report), never a conflict on every sync.
  - Decided by C3's text and kept: owned edited by the app is **always** seeded, even when `merge-file` is
    clean (the merged result in the tree, `UU` until reviewed): an owned file the app edits is a fork of
    Oliva's code, and a sync must say so.
  - 💥 also: without the explicit `chmod` the 755 is lost; without seeding, an app's edit to a file the kind
    deletes passes silently; without the manifest's rename the edit stays behind in a `UD` on the old path.

- **OM9 (2026-12-09)**: OM1–OM4 kept as the probe the runbook promised (`tests/scaffolding/compose-probe.sh`,
  `config` only, asserting), and both probes run on **Compose 2.26.0** (the minimum, this machine) **and 5.8.1**
  (the latest release, downloaded into a scratch plugin directory): every assertion held on both, OM8's
  identity and its 33 combinations included. OM8 also passes from a shallow clone (what `actions/checkout`
  gives). Both probes are now steps of CI's `compose-ends` job (matrix 2.26.0 and the runner's; Oliva's only,
  "nothing to do" in an app); actionlint reports the same two pre-existing findings before and after.
  🔍 **The runner's own Compose not seen yet**: it needs the branch pushed (the maintainer's call).
  `merge-probe.sh` (OM5–OM6) is superseded by OM10's probe, which covers both. OM7 needs no Compose of its own
  beyond what OM8's tree showed.

**Q7 (from OM13; answered 2026-12-09: OS18, keep it):** with queue (or realtime, or scheduler) absent, the **default** backend
keeps its inert joint code (AMQP transports, Mercure bundle, supercronic). *Where it came from:* OM13 found
it in the backend's own files. *What it blocks:* B1/B6 (what a birth removes) and the S2 promise ("unused
services ship to every app"). *Recommendation:* keep it in 1.15.0. Removing it would make the default
backend's files differ per app (the owned-file hash, the sync's 3-way, drift) for config that costs nothing
at runtime; the guards already detect real use (`queue-guard`, `realtime_guard`). The services, images, ports,
secrets and directories of the absent slot do go, which is what S2 measured. Revisit when a backend kind
makes the joints per state anyway.

Write the results into the epic ("Scaffolding measurements") and the answers to Q1–Q6 into "Decisions"; rewrite
the steps below if a measurement contradicts them (phase D's rewrite found N1–N7 that way).

### Phase A — the state model (no behaviour change)

**A1 — one reader.** `scripts/lib/slot-state.sh` (self-contained: the deploys source `scripts/lib/*` without
`lib.sh`): `oliva_state <slot>`, `oliva_states`, the capabilities of H2 (`slot_is_oliva_default`,
`slot_owned_by_app`, `slot_tested_from_outside`, `slot_present`) and the validation of C9/C10. States and kinds are
read from data (`slot-paths.txt`, `scripts/oliva/kinds/`). Every reader of H1 calls it; the CI steps source it
instead of their `case`. `backend-slot.sh` keeps its card and conformance functions, built on it.
**A2 — every `== custom` becomes a capability.** One by one, with the grep test of the table.
**A3 — the rules engine.** `slot-rules.txt` (C1–C10 as data) and `oliva_states_check`, called by doctor, verify,
the deploys (before `down`) and CI. Proof: the three apps unchanged (config identical, every guard as before);
💥 each rule broken in a marker.

### Phase B — absent, every slot

**B1 — compose by slot and joints** (OM8's design), `compose-files.sh` from the marker, `compose.yaml` including
`compose/state.yml`, the rendering and its guard. **B2 — the gateway** (OM7). **B3 — env** (N5). **B4 — every
guard and verify step** silent on an absent slot. **B5 — `deps.sh`, `base_images`, Trivy, EOL**: an absent slot's
images and runtimes are not scanned or reported. **B6 — birth flags**: `./oliva init "Name" --frontend=absent
--queue=absent …` (spelling decided in step 0), C1–C10 checked before anything is written, the slot's paths
removed, the marker written, `state.yml` rendered, `.env` profiles set for the present opt-in slots. **B7 — the
slot rule** keeps absent paths absent on every sync (custom's rule, generalized). **B8 — the layer guard** (N4).
Proof per step: the sensitive-point rows of phase B; a birth of each combination class deployed in the
simulation.

### Phase C — the kind mechanism (with a test kind, before FastAPI)

**C1 — the manifest** (`kind.txt`: classes, paths confined to the slot, `requires database`, supported joints,
declared hooks, env manifest rows, tier). **C2 — birth by materialization.** **C3 — the kind rule in the sync**
(after the identity and slot rules): per class as decided (owned with app edits → seeded conflict; shared →
`merge-file`, conflicts seeded; app untouched, new app files announced; lock → `sync.sh locks`; renames and
deletes from the manifests' difference; modes set explicitly). **C4 — drift and fingerprint** (N6) in doctor,
verify, deploys. **C5 — `sync.sh locks` per kind.** A minimal **test kind** under `tests/` (not shipped) proves
C1–C5 with every 💥 before FastAPI exists: the mechanism is proven by a second implementation, as phase C proved
the contract with the Python control backend.

### Phase D — the FastAPI kind, to the contract

The kind's files under `scripts/oliva/kinds/backend/fastapi/`, with OM12's choices: three targets; `/health` out
of the `/api` router, no database; routes under `/api` (the gateway forwards the full path); `oliva-migrate`
(Alembic, advisory lock, all-or-nothing, fail fast); `oliva-seed` in staging/dev only, its code never copied
into prod; `oliva-test` (pytest on a `_test` database it derives and refuses otherwise); probes in staging/dev;
the error envelope from day one (better than the default, X20); proxy headers trusted from the gateway only;
`PYTHONDONTWRITEBYTECODE`, the host's UID in dev, the source mounted outside `/app/config/jwt`'s parent (X38's
shape); an extension point for system packages (`backend/apt-packages.txt`, the role of `php-extensions.txt`) so
an agent never needs to edit the owned Dockerfile; the build inputs' hash baked for doctor's "image vs source";
its card filled out of the box. Proof: `./oliva conformance` every clause, every 💥 of the contract's suite, plus
the table's FastAPI rows.

### Phase E — the FastAPI net (what makes it "official")

`deps.sh` for the kind: report, update within ceilings (the ceiling guard for `pyproject.toml`), audit (OM12's
tool), runtime and EOL for Python, base images; `sync.sh locks` for `uv.lock`; `release.sh` audits every official
kind's lock (N8). The official tier's promise written so it can be checked (epic, open question 4), in
`docs/oliva/` (a kinds page). Proof: the table's "Kind net" and "Runtime" rows.

### Phase F — states after birth (Q4)

`./oliva slot <slot> <state>`: the same rules engine; absent → default materializes exactly what a born-with app
has at this version (from `oliva-upstream`'s tag of the local version); default → absent refuses on evidence of
use (async routes, Mercure references, app edits in the slot's paths); backend, database and kind changes
refused with the reason. Proof: the "Transitions" row.

### Phase G — CI, docs, release

CI: one job per official kind (birth from the checkout, conformance, verify, negatives, as `custom-backend`
does) and one per combination class (births of the valid classes, refusals of the invalid ones); OM9's probe.
Docs: agent guide, README, roadmap item 3 corrected (absent, the shared-infra flag per Q2), backend contract
(official kinds), `UPGRADING.md` 1.15.0 (no action for an existing app: no line is default; the engine renders
`state.yml`). Release with method item 7.

## Results

(The ledger: one line per step done, with its commit and what was measured.)

- **P1 — hand-off** (`feat/sync-handoff`, 2026-12-09). `sync_handoff` (22 lines, the only frozen part) +
  `scripts/oliva/sync-engine.version` (protocol 1) + `OLIVA_DATA_ROOT` (lib.sh, backend-slot.sh
  `oliva_data_file`, sync.sh: derived from where the engine runs). 🔍 N1's list, measured by grep of the
  `start` path: Oliva data read relative to the cwd = `slot-paths.txt`, `slot-services.txt` (at source
  time), `owned-paths.txt` fallback, `project-paths.txt`, `unbound-constraints.php`; app state that must stay
  the checkout's = `OLIVA_VERSION`, `.oliva-app`, `.oliva/acked-version`. Proof `tests/sync-handoff.sh`
  (H1–H5, N3; ~20 s, no docker), green twice in a row. Each 💥 ran alone and turned red for its reason:
  hand-off call removed → no trace (H1); an engine reading the cwd's data → sees the app's OLDTREE/bogus
  markers (H2), and leaves its directory (the cleanup is tied to the data root); `OLIVA_SYNC_HANDED_OFF` at
  the app's `scripts/oliva`, at the app's root, at a decoy `oliva-sync.*` → nothing removed (H3); `check` →
  nothing of the ref runs, no temp dir (H4). Product mutations, each alone: the destination's EXIT cleanup
  removed → H1 and both "while merging" red; the old engine's EXIT trap removed → both "while extracting"
  red; the temp-root check removed → the "app's root" 💥 red. **Measured and acted on:** INT/TERM traps on
  either side changed nothing (bash runs the EXIT trap on SIGINT/SIGTERM), so they were dropped. Real path:
  copies of the three apps (1.14.0) synced to a test 1.14.2 by their own 1.14.0 engine (clean, no hand-off,
  as expected), then to a synthetic 1.14.3: all three handed off (trace from `oliva-sync.*`), clean merge,
  rc 0, no temp dir, clean tree. Regression: sync-slot-rule, slot-ownership, compose-layout, adopt-layout,
  init-custom, custom-guards, verify-slot. Seen, pre-existing, not acted on: `upgrade_notes` prints the whole
  history when the app's version has no section (only possible on an unreleased version: `release.sh`
  requires the section).
- **P2 — deps by slot state, and the die-in-`$(…)` class** (`feat/sync-handoff`, 2026-12-09). H3 reproduced
  on a custom app born from a release cut, **worse than recorded**: `report` died silently after its first
  header (a `grep` with no match under `pipefail` ended an assignment under `set -e`); `audit` ran
  `docker run ""` ("invalid reference format"), then said "composer: failed, rerun" and **"runtime (PHP):
  ok"** for a layer that never ran; `update` died on a missing FROM. Fixed: the composer, PHP-runtime,
  FrankenPHP and PHP/Symfony EOL layers run for `backend=default` only, `SKIP (backend=custom: outside
  Oliva's net)` once per layer, rc only from what ran; `update` adds only files that exist. 🔍 the class, by
  grep of every function that dies against every `$(…)`: `composer_tool_image` (2 callers) and `generate`
  (5). **`generate` was reachable**: a manifest row `gen:hexzz` made `env init` print the error, write the
  secret EMPTY, report it "generated" and exit 0 (and `handle_jwt_passphrase`, run under `|| failed=1`,
  would have re-encrypted the key with an empty passphrase). Fixed twice: the manifest reader refuses a
  `gen:` that is not `gen:hexN` with N >= 16 and a `same:` that names no variable (every `env check`:
  verify, doctor, deploys), and every caller stops (`|| exit 1`). Found on the way and fixed:
  `backend_base_image` (and env-check's copy) took any FROM line that mentioned `frankenphp_upstream`, so a
  renamed stage became the image "frankenphp_upstream"; `composer_tool_image` ignored a failed
  `docker build` and ran the tag anyway; the audit's runtime row said "ok" for a check that could not
  verify in a default app too (now "not checked, see above"); `audit_summary` died silently when yarn's
  output had no "vulnerabilities found" line. Proof: the three commands in a custom app (report rc 0 with
  three SKIPs; audit rc only from yarn and Trivy; update rc 0, the commit holds only `yarn.lock`), a default
  app as control (composer, EOL, runtime as before), and `tests/deps-slot.sh` (D1–D5, ~8 s). 💥 each alone,
  red for its reason: callers without `|| exit 1`/`|| return 1` → empty secret "generated" rc 0 /
  `docker run ""`; no build check → "Unable to find image"; old `git add` → `pathspec` rc 128 after verify;
  old yarn line → summary cut; custom runtime row → "ok" again. Inferred, not measured: `frontend_base_image`
  returning empty would give a noisy (not silent) "invalid reference" in `run_yarn`; the frontend is
  Oliva's in every app until 1.15.0.
- **P3 — release 1.14.2** (2026-12-09). `UPGRADING.md` 1.14.2 (no action; how to reach 1.14.2 first from
  1.14.0/1.14.1, N14's half that exists today), lint green. CI on the branch (`workflow_dispatch`, run
  48341860083): 16 jobs green. `./oliva verify` green on the final code (free host ports: another app's dev
  stack held 80/5432). Full battery green (sync-handoff, deps-slot, sync-slot-rule, env-secrets, verify-slot
  and nine more). `release.sh 1.14.2`: composer audit clean, tag on `release` (`bc82b07`). Real path, copies
  of the three apps (1.14.0): `sync.sh start v1.14.2` by their own engine (no hand-off: 0 `>> handing off`
  lines, no trace; clean merge, rc 0), then to a synthetic 1.14.3 cut from that `release`: all three handed
  off (trace from `oliva-sync.*`), clean, rc 0, no temp dir, clean tree. Note for whoever greps a sync log:
  the 1.14.2 notes quote the hand-off line; count `^>> handing off`. The new tests (sync-handoff,
  deps-slot) are not CI jobs (Oliva's tests run locally before a release, as the method says).
