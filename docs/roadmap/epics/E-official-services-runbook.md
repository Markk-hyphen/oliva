# Runbook — scaffolding: slot states, absent slots and official kinds (1.14.2 + 1.15.0)

How to execute [`E-official-services.md`](E-official-services.md), now the scaffolding epic (roadmap item 3).
Written for a session with no memory of the planning, possibly run by a smaller model. The backend-slot
runbooks (phase C, [`E-backend-slot-runbook-c.md`](E-backend-slot-runbook-c.md); phase D,
[`E-backend-slot-runbook-d.md`](E-backend-slot-runbook-d.md)) are the model for method and tone.

Markers: **⚠** a dangerous point · **🔍 re-check** an assumption to measure before acting ·
**💥** a deliberate break that MUST turn red; if it stays green, the step is not done.

**In one line:** an app is born choosing, for every slot but the gateway, one state — Oliva's default, an
official kind (the mechanism only: no official kind ships with this epic, OS19), its own (`custom`) or nothing
(`absent`) — and every tool of Oliva (compose,
gateway, guards, env, deps, sync, CI) honours that choice, refuses the combinations that cannot work, and
keeps honouring it on every sync.

**State (2026-12-10):** 1.14.2 released (P1–P3, ledger below). 1.15.0: step 0 done (OM7–OM10, OM13; OM11
after phase B; OM12 carried out of the epic with phase D, OS19), phases A–G **rewritten after a point-by-point re-analysis** (R1–R22
below: four suspicions confirmed and folded into the steps, the rest dismissed with their evidence). **Scope cut (OS19, 2026-12-10): phases D and E
(the FastAPI kind and its net) leave the epic** for the open official-kinds track; phase C proves the mechanism
with an executable test kind. Phase B and OM11 done (ledger). **Release split (OS20): 1.15.0 = A + B + F + G, plus X48 and X49; the kind mechanism (C) goes to 1.16.0.** X48, X49, phases F and G done: **1.15.0 released** (tag `v1.15.0`, ledger). The deferred deps cycle shipped as **1.15.1** (2026-12-18). Next: phase C (1.16.0); its measurements are done (ledger, "Phase C, measurements"), OS21–OS24 are decided, and C1 to C4 are done on `feat/kinds`. **Size:** 1.14.2 one or two sessions; 1.15.0 six to ten.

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
| OS11 | **Build order:** the state model first, then absent for every slot, then kinds (FastAPI; the kind itself left the epic by OS19, the mechanism stays). Whether 1.15.0 ships all three or splits is decided by size at the end of phase B, never by cutting the design. |
| OS12 (Q1) | **The scheduler is a slot of its own**, states `default`/`absent`, backend-tied (C3, C7); N11 settles its overlap with `backend/`. Maintainer, 2026-12-09. |
| OS13 (Q2) | **Shared infra is not a birth flag.** It stays a property of the host (its `.env` and the script it runs); "external database/broker" is not a slot state; the roadmap's `--shared-infra` is corrected in phase G. The crossing onto shared infra moves no data today: recorded as T10, owed to the future `oliva-shared-infra` kit, which automates it for an Oliva-based app. Maintainer, 2026-12-09. |
| OS14 (Q3) | *(carried to the official-kinds track by OS19)* **FastAPI v1 supports no joint** (no queue, no realtime publishing, no scheduler); birth refuses those combinations naming the reason and that they are planned. Official kinds are not being polished now. Maintainer, 2026-12-09. |
| OS15 (Q4) | **`./oliva slot` is in scope, restricted, and must read clearly for the user**: `./oliva slot` alone prints every slot, its state, one line of what it means and the states it can move to; a transition first says what it will do (files, variables, services, profile to switch on) and asks; a refusal names the concrete evidence (`src/Message/Foo.php` is routed async in `messenger.yaml`), not the rule number. absent ↔ default for queue, realtime, scheduler and frontend; backend, database and kind changes refused. Maintainer, 2026-12-09. |
| OS16 (Q5) | *(carried to the official-kinds track by OS19)* **FastAPI's docs live at `/api/docs` (schema `/api/openapi.json`), Swagger UI's assets served from the kind's image in dev and staging, docs off in prod (`docs_url=None`); the gateway's CSP is never loosened.** Measured 2026-12-09: FastAPI 0.115 loads `swagger-ui-bundle.js`/`.css` from `cdn.jsdelivr.net` and its favicon from `fastapi.tiangolo.com` (both outside `'self'`); the three files of `swagger-ui-dist@5` weigh 1.9 MB against 118 MB for `python:3.13-slim` (≈1.6 %, the maintainer's threshold for "relatively little"). Staging cannot end up calling production through the docs: the served schema has no `servers` (or a relative one, `[{"url": "/api"}]` with `root_path`, measured from a staging host), so "Try it out" calls the page's own origin. Rule for the kind: never an absolute URL in `servers`, never one read from a variable staging could inherit from `.env`. 🔍 OM12 still measures the blank page in a browser behind the gateway. |
| OS17 (Q6) | **1.15.0 bumps `compose_layout`, written by the 1.15.0 engine during the sync** (reached through OS9), which also renders `state.yml`. Not bumping would leave the guard saying "adopted" on an app that never crossed (a silent green) and lose the only signal that tells crossed apps from the rest. Plus N14. Maintainer, 2026-12-09. |
| OS18 (Q7) | **With queue, realtime or scheduler absent, the default backend keeps its joint code** (AMQP transports, Mercure bundle, supercronic), inert: its files stay identical in every default app (owned hash, 3-way, drift); the absent slot's services, images, ports, secrets and directories go. Revisit when a backend kind makes the joints per state. Maintainer, 2026-12-09. |
| OS19 | **Official kinds are not part of this epic: they are an open track that never closes.** Phases D (the FastAPI kind) and E (its net) leave the epic; OS14, OS16 and OM12 travel with them as the design of the first candidate. Oliva takes on a kind when it is sustainable and a community stands behind it, one at a time, each with its own phase 0 (roadmap, "Official kinds: an open track"). The epic ships the **mechanism** (C1–C5) and proves it with fidelity, not with files alone: the test kind is executable (its files are the control backend of `tests/custom-backend/backend`, which already passes conformance), born with `--backend=testkind`, built, `./oliva conformance` and `verify` green at v1 and again after each sync (v2, v3, with app edits inside the slot), and it carries a small lockfile for C5's `lock` class. Until an official kind ships, `--backend=<name>` for a name that is not one refuses saying no official kind exists yet and that `--backend=custom` is available. Maintainer, 2026-12-10. |
| OS20 | **The release split (OS11, decided at the end of phase B): 1.15.0 ships the state model (A), absent slots (B), `./oliva slot` (F) and CI/docs (G), plus the fixes of X48 (a sync to an unknown ref says "nothing to bring", rc 0) and X49 (the straight crossing's cascade of reds) found by OM11. The kind mechanism (C, with its executable test kind) goes to 1.16.0.** Why: B is done and proven on the three apps (OM11); F cannot wait (the guards of B4 and UPGRADING's B6 action already name `./oliva slot`); C is the riskiest phase and gives the three apps nothing today. Maintainer, 2026-12-10. |
| OS21 | **The kind rule's base comes from git, located by the marker and checked against the files; no receipt.** (1) The marker records the Oliva version the slot's files came from. (2) The base is `kinds/<slot>/<kind>/` at the **oldest first-parent commit of the merged ref holding that `OLIVA_VERSION`**: never any ancestor (87 ancestors of `release` say 1.14.2, one on its first-parent line), never the app's tree, where the app may have edited `kinds/`; the new side is read from the ref too. (3) Before merging, what that version brought over the previous different one is looked for in the slot: **none of it there → refused, naming the version; some files without it → named, and the sync goes on** (the app rejected it, or the record is false: the content cannot tell). No version, or one not on that line (a typo, a shallow clone) → refused. Discarded, measured (M2): a receipt in the app (a second source of truth: regenerated, edited or wrong, it loses changes silently), the merge base alone (silent after a merge by hand), exact matches of the owned files (blind when all were edited; refuses a backport), and the nearest version by changed lines (**approved first, then withdrawn**: it refuses, on every sync, an app that rejected one big change on purpose). Maintainer, 2026-12-18. |
| OS22 | **What a kind can do and what an app uses are two facts, in two files.** `kind.txt` says what the kind supports (data, the same in every app); `backend/CONTRACT.md`, which the kind ships with its clauses answered (class `shared`: the app edits its declarations, the kind its clauses), says what this app uses. "Uses queues: yes" under a kind that supports none is refused, and `./oliva slot queue absent` reads the card under a kind as it does under `custom`. Discarded: `kind.txt` alone (it cannot know whether this app sends messages: a worker that never runs would go unsaid). Maintainer, 2026-12-18. |
| OS23 | **A kind's compose files (`compose/backend/dev*.yml`) are not edited in an app**, like the default's: the `compose-layout` guard compares them with the kind's own copies, and the app's dev changes go in `compose.override.yml`. base, prod, shared and staging stay Oliva's for every backend. Discarded: handing them to the app as under `custom` (nothing would tell an edit, a missing file or the default's file in their place). Maintainer, 2026-12-18. |
| OS24 | **A kind's lockfile is updated from the app's lock, replaying exactly the versions the kind changed, and never below what the app already has**; each package kept for that reason is named. The base is OS21's. The kind's build refuses a lock that does not match its manifest (uv: `--locked`, never `--frozen`). Accepted cost: a version the app keeps may be a combination the kind never tested. Discarded, measured (M5): resolving from the app's lock (misses the kind's versions), from the kind's lock (moves the app's own packages), from nothing (both), and merging the lock as text. Maintainer, 2026-12-18. |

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
- **State file:** `compose.state.yml` (root; R1), rendered from the marker, the only thing a bare `docker compose`
  reads to know what is present (below).

## The state model

Two lists per slot (R4, R5, R14): **the app's when custom** (the slot rule keeps them the app's on every sync)
and **removed when absent** (birth removes them; the slot rule keeps them absent). They differ: `.env.backend`
and the scheduler's crontab are not Oliva's code but are the slot's.

| Slot | States | The app's when custom | Removed when absent | Note |
|---|---|---|---|---|
| backend | default, fastapi, custom, absent | `backend/`, `docs/examples/`, `compose/backend/dev.yml` and `compose/backend/dev.*.yml` only (R23, R24), **`.env.backend`** (R4) | the same, plus every joint with the backend | absent takes its joints with it |
| frontend | default, custom, absent | `frontend/`, `compose/frontend/`, `.env.frontend` (OM13) | the same | frontend kinds later (OS7) |
| database | default, absent | — | `compose/database/`, joints with the database, `compose/backend/dev.*+database.yml` (B4) | "external" stays a topology (OS13) |
| queue | default, absent | — | `compose/queue/`, `compose/joints/backend+queue/`, `compose/backend/dev.queue.yml` (B4) | |
| realtime | default, absent | — | `realtime/`, `compose/realtime/` | |
| scheduler (OS12) | default, absent | — | `compose/scheduler/`, `compose/joints/scheduler+database/`, `compose/backend/dev.scheduler*.yml` (B4: **not** `backend/scheduler/`, the backend image copies its crontab) | the crontab is the app's content (not in `owned-paths.txt`): seeded empty at birth, never overwritten (R5) |
| gateway | default | — | — (never absent) | the root `compose.base.yml` (OM8) |

Joints (OM8): `backend+database` (the `migrate→database` edge), `backend+queue` (`worker`),
`scheduler+database` (the dev edge). A joint's directory exists exactly when both ends are present.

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

**Rules in code, capabilities in data (R6, changed 2026-12-09).** The first draft put C1–C10 in a rule file
"so an old reader never decides by code" (#55). OS9 removed that risk: every sync runs the destination's
engine, and doctor, verify and the deploys run the tree's code, which the merge just brought. What varies
per state is **data**: what a backend state needs and supports (`needs database`, `supports queue`,
`supports scheduler`, `publishes realtime via bus`) — for `default` in `scripts/oliva/slot-states.txt`, for a
kind in its `kind.txt`, for `custom` from its card (`backend/CONTRACT.md`, already read by `backend-slot.sh`).
The ten rules are one function over that data. A new kind adds data, never a rule.

## Measurements taken while writing this runbook (OM1–OM6, 2026-12-05)

Compose 2.26.0 (Oliva's minimum) and git 2.43, in a scratch directory. Kept as probes in step 0:
`tests/scaffolding/compose-probe.sh` (OM1–OM4) and `tests/scaffolding/om10/run.sh` (OM5–OM6 and more).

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
  **`compose.state.yml` at the root** (R1: not `compose/state.yml`, which sits inside the Oliva-owned `compose/`):
  the app's, **rendered** from the marker by the engine (birth, transitions, sync, `init --adopt`), listing
  the dev files of the present slots and joints, paths relative to itself (OM3). On Oliva's `main` it is a
  project file (`project-paths.txt`, rendered for all-default), so `release` never carries it and a sync never
  touches an app's. ⚠ The epic of phase D warned
  that a tracked rendered file drifts and gets regenerated by the previous version's generator; OS9 removes
  the second half, and a guard removes the first: `compose-layout` is red when `compose.state.yml` differs
  from the rendering of the marker, naming the fix.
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
| State file drift (N9) | a hand edit loading a slot the marker says is absent | edit `compose.state.yml`: `compose-layout` red in doctor, verify, deploy | B |
| State file location (R1) | the app's rendered file classed as drift of Oliva's `compose/` | the state file inside `compose/` → the sync's drift report names it (the reason it lives at the root) | B |
| Absent slot's files (R13) | a slot's compose files back in the tree with the slot absent | leave `compose/queue/dev.yml` with `queue=absent` → `compose-layout` red | B |
| Layer views (R2) | `verify`'s layer step and the deploys stopping on every app | views built from `compose.yaml`'s include list → red everywhere; from the marker → green | B |
| Gateway on staging (R3) | staging answering 404 on `/api` with the backend present while `up --wait` passes | backend present on staging, staging knob unset → `/api/x` reaches the backend | B |
| `.env.backend` (R4) | a custom app's `.env.backend` rewritten with FrankenPHP defaults on every sync | Oliva changes `.env.backend`; a custom app syncs → untouched, no conflict | B |
| Gateway (N10) | 502 for an absent slot, or a route to nothing | backend absent: `/api/x` → 404 JSON; frontend absent: `/` → 404; `/gateway-health` 200 | B |
| Env (N5) | a secret generated or demanded for an absent slot | realtime absent: no Mercure key generated, `env check` silent about it | B |
| Layer (N4) | a half-defined service | `backend:` block in `compose.app.yml` with backend absent: refused | B |
| Guards on absent | a guard running against a missing service | every guard and verify step with each slot absent: silent, green | B |
| Births (C1–C10) | an invalid app born | each invalid combination: refused, nothing written, message names the rule | B |
| Kind paths | a kind writing outside its slot | a manifest line `owned x compose/frontend/dev.yml` in a backend kind: refused at load | C |
| Classes | an app's edit lost | owned edited by the app → seeded conflict even when it merges cleanly (never theirs blindly); owned edited, unchanged in the kind → left, drift (OM10); shared both sides → merged; a CRLF copy → merged on LF, CRLF kept; app → untouched; lock → regenerated | C |
| Renames by manifest (#57) | an edit left behind, or carried to the wrong file | the manifest renames a file the app edited: the edit arrives at the new path (OM10); without the manifest's rename it stays in a `UD` on the old path; a stale `renamed` line in the next version: harmless (one hop) | C |
| Mode (OM5) | a hook losing `+x` | Oliva makes a kind file executable: executable after sync | C |
| rerere (OM6, OM10) | a resolution asked twice | the same sync redone: text resolutions replayed, still `UU` until `git add`; binary and delete/modify are not recorded and nothing claims they are | C |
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
  **The runner's own Compose, seen** (branch pushed, `workflow_dispatch` run 48350800510, 16 jobs green): **Compose
  5.1.3**, `compose-probe: every assertion held`, `om8: every assertion held`. OM9 closed: 2.26.0, 5.1.3, 5.8.1.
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

### Re-analysis after step 0 (R1–R22, 2026-12-09; R23–R24 found in B1)

Every point of the plan re-read against step 0's results and the code, each sensitive point doubted. **Measured**,
**read** (in the code, with the place) or **inferred** is said for each. Confirmed suspicions changed the steps
below; dismissed ones keep their evidence so nobody re-opens them blind.

| # | Suspicion | Verdict | Consequence in the steps |
|---|---|---|---|
| R1 | `compose/state.yml` lives inside `compose/`, which `owned-paths.txt` gives to Oliva whole: the sync would class the app's rendered file as drift of an Oliva file | **confirmed, read** (`owned-paths.txt`: `compose/`) | the state file is **`compose.state.yml` at the root**, a project file on `main`; B1 re-runs OM8's identity with it (🔍) |
| R2 | `oliva_compose_views` (the layer guard's dev views) parses **`compose.yaml`'s include list** with awk: with `compose.yaml` including only the state file, Oliva's view has no slot files | **confirmed, read** (`compose-files.sh`, `oliva_compose_views`, dev branch; it returns 1 "no slot files": loud, but `verify` step `layer` and both deploys would stop on every app) | B1: the views are built from the marker by the same function as the lists; 💥 |
| R3 | OM7's note for B2 ("staging's base line uses `STAGING_` names") puts `OLIVA_GATEWAY_BACKEND` in the gateway's **staging** file, loaded **after** `compose/backend/base.yml`: staging would say `absent` with the backend present. `/api` 404 in staging while `up --wait` passes (the backend's own healthcheck): **silent** | **confirmed by reading the load order** (OM8's `files`: levels base → prod → shared → staging; OM7's measurement only edited the base level) | B2: two variables. The slot's **presence** (`OLIVA_GATEWAY_<SLOT>`) is set only by slot files, base level; the **external** suffix (`OLIVA_GATEWAY_<SLOT>_EXTERNAL`) by the gateway's level files from the right knob (`STAGING_` on staging). Import `backend.{$OLIVA_GATEWAY_BACKEND:absent}{$OLIVA_GATEWAY_BACKEND_EXTERNAL}.caddy`; 💥 staging with the backend present → `/api/x` reaches it |
| R4 | `.env.backend` (root, tracked) is read only by backend-slot services, outside every slot path: (a) with the backend absent it syncs forever (OM13's `.env.frontend` case); (b) a custom app's `init` renders its own, so every Oliva change to it conflicts | **(a) read; (b) measured** — a custom app born from v1.14.2, synced to a synthetic 1.14.3 that adds a line to `.env.backend`: `CONFLICT (content)`, rerere preimage, and the hint `[MANUAL] combinar: mantener lo del fork + traer lo nuevo de Oliva`, which invites FrankenPHP variables (`CADDY_EXTRA_CONFIG`…) into a non-PHP backend | `.env.backend` joins the backend's custom list and absent list (B7); friction S5; `UPGRADING.md` 1.15.0: the sync stops touching a custom app's `.env.backend` (no action) |
| R5 | `backend/scheduler/crontab` is in no `owned-paths.txt` line: it is the **app's content** (it fills it), not Oliva's code. The "longest path wins" overlap rule (N11) would hand Oliva a file the app writes | **confirmed, read** | the crontab is in the scheduler's **absent** list only; default seeds it at birth (empty), never overwrites; N11's rule applies to removal, not ownership |
| R6 | Rules as data (a rule file and an engine) were justified by #55's frozen reader | **obsolete after OS9** (read: `cmd_start` hands off; doctor/verify run the tree's code) | capabilities in data (`slot-states.txt`, `kind.txt`, the card), C1–C10 in one function; smaller, same guarantees |
| R7 | The env check judges `GATEWAY_BACKEND_UPSTREAM`'s default `backend:80` "a name that is not a service" when the backend is absent | **dismissed, read** (`env-check.sh`: "Oliva's own default for this stack: nothing to judge") | B3 runs it with each slot absent to keep it so (🔍) |
| R8 | `realtime_guard` fires on every default app with realtime absent (the default backend references Mercure) | **dismissed, read**: it greps `backend/src` only, and `init` without `--demo` removes `LiveController.php`, the only reference there (`messenger.yaml` is config) | B4: its message, when realtime is absent, names `./oliva slot realtime default` instead of the profiles; 💥 restore `LiveController` with realtime absent → red with that fix |
| R9 | `x-backend-build` (a file-local anchor) copied into three files (OM8) drifts | **real but static** | B1: a unit test asserts the three blocks byte-equal; 💥 edit one |
| R10 | The layer guard compares Oliva's view with the app's: dev loaded with `-f` shows a top-level `x-backend-build` the include hides (OM8) — a false "the layer adds a key"? | **open** | B8 runs `tests/layer-guard.sh` on the split layout first (🔍), before any change to the guard |
| R11 | An app on 1.14.x merged by its own old engine (N14): `compose.yaml` now includes a state file nobody rendered → a bare `docker compose` fails ("no such file") | **inferred** (loud, not silent) | the `compose-layout` guard names `./oliva init --adopt` (it already brings a checkout to the current layout, idempotent: no new command); 💥 in OM11 |
| R12 | "present" (a slot's files loaded) and "on" (its profile in `COMPOSE_PROFILES`) are two things. An existing app (no line = default = present) with the queue's profile off must keep exactly today's stack | **confirmed by OM8's identity** (default profiles = same `config`) | birth sets the profile of each present opt-in slot (B6); existing apps untouched; doctor says "queue present, profile off" only as information |
| R13 | `compose-layout`'s hash list (`compose-layout.sha256`) covers every Oliva compose file: with a slot absent its files are missing, and the guard would call the app "edited" | **inferred from the guard's design** | B1: the list is checked against the state: files of present slots and joints hash-equal, files of absent ones **must be missing** (present = red, like a hand-edited state file) |
| R14 | Joint directories (`compose/joints/…`) belong to no slot path | **confirmed** (OM8 created them) | `slot-paths.txt` gains joint rows; birth and the slot rule remove a joint when either end is absent |
| R15 | `env init` creating `secrets/jwt` with the backend absent; a bind source then missing | **read** (only backend-slot services mount it; `bind_guard` checks loaded services) | B3: secrets of absent slots neither generated nor demanded (N5 generalized from `OLIVA_MANIFEST_SKIP_SLOTS`) |
| R16 | Verify steps and deploy checks assume services exist | **read**: `health` (gateway → `backend/health`), `migrations`, `schema`, `tests`, `gate`, `php-version`, `worker-mode`, `dev-cache`, `prod-worker`, `queue`, `names`; deploys: `up --wait` on the backend's healthcheck, the image gate, conformance state | B4: `step_present <slot>` next to `step_default`, `SKIP (<slot> absent)`; the table in B4 lists each |
| R17 | `./oliva slot` (F) materializes "from the tag of the local version": offline, or tags not fetched | **inferred** | F: refuses naming `git fetch oliva-upstream --tags`; never falls back to the tree or `release`'s tip |
| R18 | rerere is promised to replay every resolution | **measured (OM10)**: only conflicts with markers | C3's message and the docs promise only that |
| R19 | Owned-and-edited, unchanged in the kind, conflicting on every sync | **measured (OM10)**, fixed in the prototype | C3 rule (3); C4 reports it as drift |
| R20 | Every app carries every official kind's sources (`scripts/oliva/kinds/` is owned) | **accepted** (size, not correctness) | C1 states it; G measures the tree's growth |
| R21 | A slot turned absent leaves containers (N15) and its volume | **measured (OM8)** | F stops them; doctor reports orphans |
| R22 | A slot's routes answer 404 while a stray container still runs | **measured (OM7)**: 404 | nothing to do; B2's 💥 keeps it |
| R23 | A custom backend's slot path `compose/backend/` would hand the app Oliva's `base`/`prod`/`shared`/`staging` backend files too: they carry the contract every backend runs under (migrate's one shot, the stop grace, the staging key pair), and the sync would stop updating them | **read** (B1, splitting) | the custom path narrows to the backend's dev files (`slot-paths.txt`, adopt-layout's `_cl_app_owned_c`); proven in `tests/compose-slots.sh`: a custom app synced 1.14.2 → 1.15.0 receives the four contract files, its `dev.yml` untouched, no Oliva dev file arrives |
| R24 | The dev blocks of the services that run the backend image in another slot (worker, scheduler, the scheduler's wait for the database) are Symfony's mounts and options: in a joint or the scheduler's file a custom backend would inherit them | **measured**: `tests/compose-slots.sh` (first run) found a custom app with the default's `scheduler depends_on database`, absent on 1.14.2 | `compose/backend/dev.<slot>[+<slot>…].yml`, loaded while every slot named is present, the backend's (custom: the app's); birth writes three for a custom app and removes the default's extras; `init --adopt` splits a 1.13 custom override the same way; 💥 the default's extra left in a custom app → identity red |

### Phase A — the state model (no behaviour change)

Goal: one reader of `.oliva-app`, capabilities instead of `== custom`, and the ten rules; **every existing app
behaves exactly as before** (no line = default).

**A0 — inventory (read-only, first commit of the phase).** Record in the ledger, by grep, with file:line:
every parser of `.oliva-app` (H1's list re-measured on today's tree: `./oliva`, `compose-layout.sh`,
`adopt-layout.sh`, `backend-slot.sh`, `ci.yml`'s copies, `init.sh`, `env.sh`, `deps.sh`, `verify.sh`, …);
every `== custom`, `!= default`, `BACKEND_SLOT` and `oliva_slot` decision, each labelled with the capability
it really asks (H2). That table drives A1–A2; a site missing from it is a site A2 forgets.

**A1 — one reader.** `scripts/lib/slot-state.sh`, self-contained (the deploys source `scripts/lib/*` without
`lib.sh`):
- `oliva_state <slot>` → `default` | kind name | `custom` | `absent`; `oliva_states` → every slot, one line each.
- Validation (C9, C10): unknown slot, duplicate line, unknown kind (listed from `scripts/oliva/kinds/<slot>/`),
  a state the slot does not take (`gateway=absent`, `database=custom`) → error naming the line and the valid
  values. **Fails on what it cannot read** (unreadable marker → error, never "default").
- Capabilities (H2): `slot_present`, `slot_is_oliva_default` (Oliva's PHP: Doctrine, PHPUnit, composer),
  `slot_owned_by_app` (the slot rule), `slot_tested_from_outside` (card, conformance), and the backend's
  `needs`/`supports` read from data (R6).
- Data: `scripts/oliva/slot-states.txt` (slot → states it takes; default's capabilities), `slot-paths.txt`
  with the two lists and the joint rows (R4, R5, R14).
- `backend-slot.sh` keeps the card and conformance functions, rebuilt on it; `oliva_slot` becomes a thin
  wrapper for one release (callers migrate in A2).
- Proof: `tests/slot-state.sh` — every state of every slot read back; 💥 `backend=fastapl`, a duplicate line,
  `gateway=absent`, `frontend=custom` twice, an unreadable marker: each red with its own message, rc ≠ 0.

**A2 — every `== custom` becomes a capability**, site by site from A0's table, one commit per tool (doctor,
verify, deps, env, compose-layout, adopt, init, CI). In CI the four `case` copies source the reader.
- Proof: the grep test (in `tests/slot-state.sh`): no `.oliva-app` read and no `== custom`/`!= default` on a
  slot outside the reader. Regression: `verify-slot`, `deps-slot`, `init-custom`, `custom-guards`,
  `sync-slot-rule`, `slot-ownership`, `compose-layout`, `adopt-layout`, all green.
- 💥 restore one old `grep -qx 'backend=custom'` in doctor → the grep test red; a capability answered wrong for
  `custom` (owned_by_app → no) → `sync-slot-rule` red.

**A3 — the ten rules.** `oliva_states_check` (C1–C10 over the capabilities), called by doctor, verify (new first
step `states`), both deploys **before `down`**, and CI's first step. Each refusal names the evidence and the
fix, not the rule number (OS15): "queue is present but the backend (fastapi) does not support queues → remove
`queue=` … or …".
- Proof: the three apps' copies (from their current version, synced to the branch): `./oliva doctor` and
  `verify` unchanged line for line except the new `states` PASS; `config` of the four stacks identical.
- 💥 each rule broken in a marker, alone, on a copy: doctor, verify and `deploy.sh` (simulation, before `down`)
  red with that rule's message; the running stack still serving after the refused deploy.

### Phase B — absent, every slot

Goal: an app born without any slot but the gateway (within C1–C10) runs, deploys, syncs and is checked with no
trace of what it left out; an all-default app's stacks stay byte-identical.

**B1 — compose by slot and joints, from the marker.**
- Split Oliva's files as OM8's `split.py` did, **by hand-reviewed commit, not by the script**: the script's output
  is the reference the review diffs against. Layout: root `compose.base.yml` (gateway, networks), then
  `compose/<slot>/{base,dev,prod,shared,staging}.yml`, `compose/joints/<a>+<b>/<level>.yml`. Today's overlay
  semantics kept (no topology change: OM8 fact 3).
- `compose-files.sh`: every stack's list from `oliva_states` (levels in order; within a level the gateway, then
  slots, then joints whose ends are present; `compose.app.yml` last). `oliva_compose_views` from the same
  function (R2). `./oliva compose-files` unchanged in its interface.
- `compose.yaml` includes `compose.state.yml` only; the renderer (`oliva_render_state`) writes it from the marker,
  paths relative to the root; called by birth, `init --adopt`, `./oliva slot`, and the sync after its merge.
- `compose-layout` guard: layout line bumped to 1.15.0 (OS17); the state file equal to the rendering; the hash
  list checked against the state (R13); a 1.15.0 tree without a rendered state file → names `./oliva init
  --adopt` (R11).
- `x-backend-build`: three copies, a unit test asserts them equal (R9).
- Proof: `tests/scaffolding/om8/run.sh` turned into the real thing (`tests/compose-slots.sh`): identity on the
  four stacks against 1.14.2 for an all-default app, from the root, from `backend/` and from `/`; the matrix of
  33 combinations; the three apps' copies identical before/after.
- 💥 (each alone): `worker` moved into `compose/backend/base.yml` → queue-absent combinations invalid; a path in
  the state file written root-relative inside a nested file → fails from `backend/` (OM3); a hand edit adding
  `compose/queue/dev.yml` to the state file with `queue=absent` → `compose-layout` red in doctor, verify, deploy;
  a queue file left in an app with `queue=absent` → red (R13); one `x-backend-build` copy edited → unit test red;
  `oliva_compose_views` reading `compose.yaml` again → layer step red on every app (R2).

**B2 — the gateway** (OM7 with R3).
- `gateway/slots/{backend,realtime,frontend}.{present,absent}{,-external}.caddy`; the Caddyfile imports
  `/etc/caddy/slots/<slot>.{$OLIVA_GATEWAY_<SLOT>:absent}{$OLIVA_GATEWAY_<SLOT>_EXTERNAL}.caddy`.
- Presence: `compose/<slot>/base.yml` adds `gateway: environment: OLIVA_GATEWAY_<SLOT>: present`; nothing else
  sets it (a layer guard rule: `OLIVA_GATEWAY_*` reserved in `layer-data.txt`). External: the gateway's level
  files set `OLIVA_GATEWAY_<SLOT>_EXTERNAL: ${<knob>:+-external}` with `GATEWAY_*` or `STAGING_GATEWAY_*`.
- `slots/` baked into the gateway image (`gateway/Dockerfile`, owned) and bind-mounted in dev
  (`create_host_path: false`), in `owned-paths.txt`.
- Proof: `tests/scaffolding/om7/run.sh` grown into `tests/gateway-slots.sh` (live): every slot present/absent,
  external, on dev, prod and **staging**; `/gateway-health` 200 always.
- 💥: staging, backend present, `STAGING_GATEWAY_BACKEND_UPSTREAM` unset → `/api/x` reaches the backend (R3: with
  the presence set in the gateway's staging file instead, 404 — the silent break); a typo in a state → the
  gateway refuses to start naming the file; backend absent with a stray backend container → 404 JSON;
  `compose.app.yml` setting `OLIVA_GATEWAY_BACKEND` → layer guard refuses.

**B3 — env** (N5, R7, R15).
- `OLIVA_MANIFEST_SKIP_SLOTS` generalized: every absent slot's rows skipped in `env init`, `env check`, the
  tracked-file scan and the staging checks; `secrets/jwt` (and `jwt-staging`) only with the backend present.
- `.env.example` keeps every variable (it is Oliva's, identical); an absent slot's lines are inert. `env check`
  says once "skipped (queue absent): RABBITMQ_*".
- 💥: realtime absent → no Mercure key generated, `env check` silent about it (**only under a backend that is not
  Oliva's default**: the default signs Mercure tokens and refuses a placeholder in production, see the B3 ledger); the skip widened by mistake to
  `backend` with the backend present → `APP_SECRET` placeholder passes — must stay red (the skip is exactly the
  absent set); the default knob `backend:80` with the backend absent → no error (R7).

**B4 — every guard and verify step on an absent slot** (R8, R16). `step_present <slot>` next to
`step_default`; `SKIP (<slot> absent)` out loud.

| Check | Needs | With it absent |
|---|---|---|
| verify `health` (gateway → `backend/health`) | backend | SKIP; the gateway step proves the route answers 404 JSON |
| verify `migrations`, `schema`, `tests`, `gate`, `php-version`, `worker-mode`, `dev-cache`, `prod-worker` | backend (default for the PHP ones) | SKIP |
| verify `queue` (queue guard, realtime guard) | queue / realtime | the guard reads the state: absent + real use (async routes, Mercure in `src`) → red naming `./oliva slot <slot> default` |
| verify `names` (shared networks) | — | only loaded services |
| deploys: image gate, conformance state, `up --wait` | backend | skipped when absent; `up --wait` waits for what is loaded |
| deploys: cron guard | scheduler | absent + a crontab with tasks → red naming `./oliva slot scheduler default` (B4: the crontab stays, the backend image copies it) |
| doctor: migrations, image vs source, worker | backend | one line "backend absent" |
| `deps.sh` (B5) | per slot | SKIP lines |

- Proof: `verify` and both deploys (simulation) on a birth of each combination class: green, SKIPs as listed.
- 💥: realtime absent + `LiveController.php` restored → queue step red naming `./oliva slot realtime default`
  (R8); `step_present` removed from `health` → verify fails on a frontend-only app (proves the gate is what
  keeps it green).

**B5 — `deps.sh`, base images, Trivy, EOL.** An absent slot's images and runtimes are not scanned or reported:
frontend absent → yarn, Node EOL, frontend base image SKIP; realtime absent → the hub image not scanned; queue →
rabbitmq image not scanned. P2's pattern (rc only from what ran). 💥 frontend absent with `run_yarn` still called
→ the empty `frontend_base_image` (P2's inferred noisy error) → `tests/deps-slot.sh` red.

**B6 — birth flags.** `./oliva init "Name" --<slot>=<state>` for every slot (`--backend=custom` already exists:
one spelling, decided). Order: parse → `oliva_states_check` on the requested states → **only then** write
anything. Then: remove every absent slot's list and joints, write the marker, render the state file, write the
profiles of the present opt-in slots to `.env`, seed the scheduler's empty crontab if present, keep N12 (the
frontend templates only for frontend=default). `--demo` checks C8.
- Proof: a birth per combination class from a `release` cut, `git ls-files` compared with the expected list (no
  file of an absent slot, OM13's lists), `verify` green, deployed in the simulation.
- 💥: every invalid combination → refused, **nothing written** (`git status` clean, no `.env`); frontend absent →
  no `frontend/`, no `.env.frontend` (N12, OM13); backend absent → no `.env.backend`, no `secrets/jwt` (R4,
  R15).

**B7 — the slot rule keeps absent paths absent, and `.env.backend` follows the backend** (R4). The custom rule
generalized: after the merge, every path in an absent slot's list that the merge brought back is removed (and a
modify/delete conflict on it resolved as deleted, said out loud); a custom backend's list now includes
`.env.backend`.
- Proof: `tests/sync-slot-rule.sh` extended: an app with each slot absent synced to a synthetic next version that
  changes that slot's files → nothing reappears, clean; R4's measurement replayed → no conflict, the custom
  app's `.env.backend` untouched.
- 💥: the rule disabled → files of the absent slot reappear (and the guard of B1 then turns red: R13).

**B8 — the layer guard on the new layout** (N4, R10). 🔍 first: `tests/layer-guard.sh` on the split layout,
unchanged guard. Then: a key on a service of an absent slot → refused naming the slot ("`backend:` in
compose.app.yml, but the backend is absent"); `OLIVA_GATEWAY_*` reserved.
- 💥: `backend: depends_on: pdf` with the backend absent → refused, not a half-defined service.

**End of phase B:** decide by size whether 1.15.0 ships A+B and kinds go to 1.16.0 (OS11). Then **OM11**: the three
apps' copies on 1.14.2 synced to the branch's release cut by the hand-off: state file rendered, layout line
bumped, rc 0, `verify` green; and an app on 1.14.1 synced straight → red naming `init --adopt`, green after (N14,
R11).

### Phase C — the kind mechanism (proven by an executable test kind, OS19)

**C1 — the manifest** (`kind.txt`; done 2026-12-18): `scripts/lib/kind.sh`, its one reader; the format is its header.
Classes (`owned`, `shared`, `app`, `lock`) with mode, `renamed <old> <new>`, capabilities (the words of
`slot-states.txt`), `hook locks`; the files under `files/` at the path they take in the app; variables in the kind's own
`env.manifest`. Refused at load: a path outside the slot's, a listed file missing or a shipped one unlisted, and a
backend kind that is not complete (Dockerfile, card with its mandatory clauses done, `.env.backend`, one dev file per
slot it supports, defining only the services that run its image). `oliva_states_check` asks it, so `doctor`, `verify`,
both deploys and CI stop on a kind they cannot read; an app without a kind never loads it. The lint (stale `renamed`,
a file git ignores, a mode that differs) runs on every kind shipped. **No tier field:** every kind Oliva ships is
official, and a field with one value decides nothing. **Not wired yet:** its variables into `env init` and `env check`
(C2, the birth needs them); the `locks` hook's arguments (C5).
**C2 — birth by materialization** (done 2026-12-18): `./oliva init --backend=<kind>` empties the slot's paths of the
default's files and copies the kind's (mode from the manifest), checked whole before anything is written. The marker
records `backend_from=<version>` (OS21's base), next to the identity lines; it goes with an official kind and only
with one, and a kind without it stops `doctor`, `verify` and the deploys. The kind's variables are read between
Oliva's and the app's: `env init` generates its secrets, staging gets its own, `env check` finds them leaking into a
service of the app, and the app's layer cannot set them. **Brought forward from C4:** the compose guard by kind (OS23),
without which no kind app could be green. **Left to C4, seen live:** `verify` and `doctor` say "your backend's own,
outside Oliva's net" and advise `HOST_UID` on a backend whose dev file sets no user; `./oliva slot queue default` still
writes the default's dev file (the guard now refuses the move instead of leaving it in place).
**C3 — the kind rule in the sync** (done 2026-12-19): `scripts/lib/kind-sync.sh`, loaded by `sync.sh start` only in an
app with an official kind. Before the merge: the base (OS21), the new kind read whole, the evidence, a file git does
not track where the kind brings one; any refusal changes nothing. Then `git merge --no-commit` (for every app, M1),
the identity and slot rules (a kind's slot leaves the default's files out, as `custom` does), the kind rule from
git's blobs, the commit only with nothing unmerged. Settled while writing it:
- **An app that turned down everything a version brought:** `OLIVA_KIND_REJECTED=<version>` in front of that sync. An
  environment variable because it crosses the hand-off; it must name the recorded version, and is asked for again on
  the next sync only while the record still points at a version whose changes are not there.
- **rerere** brings a resolution back into the tree and the file stays unmerged, whatever `rerere.autoupdate` says.
- **Renames are followed through every version skipped**, each version's lines for its own hop: an app two versions
  behind keeps its edit on the last name, although the newest manifest no longer has the first line.
- A record older than the files, or one false record plus a change ported by hand: OS21's known limits, unchanged.
- The slot tables are read once per sync: read again for every file, they took 34 s of it in a kind app.
**C4 — drift and fingerprint** (N6, R19; done 2026-12-19): `backend_files_guard` in `scripts/lib/backend-slot.sh`, run by
`doctor`, `verify` (step `app`) and both deploys, there before env check (which reads the variables of the backend the
marker names). **Red:** `backend/` holds another backend than `.oliva-app` names (the default's, another kind's, none of
its files), or the marker lost its `backend` lines and the files are a kind's. **Said, not red:** the kind's owned files
the app edited (bytes or mode) or deleted. Shared files are the app's to edit: silent. `docs/` gone is a deploy's host,
not drift. The compose files keep their own guard (C2), red on an edit. Settled while writing it:
- The fingerprint is `backend/Dockerfile`, exact for a kind, the FrankenPHP stage for the default. Known limit: a marker
  without its lines **and** an edited Dockerfile is not recognised as a kind; the compose layout guard is red there,
  since the kind's `compose/backend/dev.yml` is not the default's.
- **The messages:** under a kind no tool says "your own backend", "outside Oliva's net" nor advises `HOST_UID`; the
  missing card names the kind's own as the way back. `deps.sh` says the kind's packages are not read: to solve before
  the first official kind ships.
- **`./oliva slot` under a kind** writes the kind's dev files from the tag, never the default's, and the card decides
  whether a slot can go (OS22). M3's dead end is closed: the move says which answer the card needs, then runs.
- **Found on the way, in 1.15.x too:** a custom app whose card answers `no` for two present slots could leave neither:
  each move was refused for the other's red. A move is now refused only for what it turns red itself.
- **A kind made the app's own** (`./oliva init --adopt --backend=custom`) drops `backend_from`, and names the slots its
  card says it does not use as the next step; the kind's dev files do not count as the app's work in those moves.
**C5 — `sync.sh locks` per kind** (the `lock` class: regenerated, never merged; OS24). After the run, the command
compares the result with the kind's new lock itself: the tool's own check passes on a lock that merely lacks the
kind's updates (M5).
**The test kind** under `tests/` (not shipped), three versions, proves C1–C5: OM10's run (every assertion) as a
real sync through `sync.sh start`, not the prototype. **Executable (OS19):** its files are the control backend
(`tests/custom-backend/backend`) plus a small lockfile, so a birth `--backend=testkind` builds and passes `./oliva
conformance` and `verify`, and so does the app after each sync (v2, v3), with app edits inside the slot kept.
Without an official kind shipped, `--backend=<name>` that names none refuses: "no official kind yet;
`--backend=custom` is available".
- 💥 each of OM10's mutations against the product code, plus: a manifest line `owned compose/frontend/dev.yml` in
  a backend kind → refused at load; the marker's kind version removed → C3 refuses (no base), never merges
  against nothing; and every situation of `tests/scaffolding/kind-base/probe.py` through the real `sync.sh start`.

### Phases D and E — carried out of the epic (OS19)

The FastAPI kind (D) and its net (E) are the first candidate of the open official-kinds track (roadmap,
"Official kinds: an open track"), not steps of this epic. Their design, as written before the cut, stays here for
that track's phase 0 (with OS14, OS16 and OM12):

> **D — the FastAPI kind, to the contract.**
>
> Starts with **OM12** (its table, unchanged). Then the kind's files under `scripts/oliva/kinds/backend/fastapi/`,
> with OM12's choices: three targets; `/health` out of the `/api` router, no database; routes under `/api` (the
> gateway forwards the full path); `oliva-migrate` (Alembic, advisory lock, all-or-nothing, fail fast);
> `oliva-seed` in staging/dev only, its code never copied into prod; `oliva-test` (pytest on a `_test` database it
> derives and refuses otherwise); probes in staging/dev; the error envelope from day one (better than the default,
> X20); proxy headers trusted from the gateway only; `PYTHONDONTWRITEBYTECODE`, the host's UID in dev, the source
> mounted outside `/app/config/jwt`'s parent (X38's shape); docs per OS16; an extension point for system packages
> (`backend/apt-packages.txt`) so an agent never edits the owned Dockerfile; the build inputs' hash baked for
> doctor's "image vs source"; its card filled out of the box; `kind.txt` declares `supports` nothing (OS14).
> Proof: `./oliva conformance` every clause, every 💥 of the contract's suite, plus the table's FastAPI rows.
>
> **E — the FastAPI net (what makes it "official").**
>
> `deps.sh` for the kind: report, update within ceilings (the ceiling guard for `pyproject.toml`), audit (OM12's
> tool), runtime and EOL for Python, base images; `sync.sh locks` for `uv.lock`; `release.sh` audits every official
> kind's lock (N8). The official tier's promise written so it can be checked, in `docs/oliva/` (a kinds page).
> Proof: the table's "Kind net" and "Runtime" rows.

### Phase F — states after birth (OS15)

`./oliva slot` alone: every slot, its state, one line of meaning, the states it can move to. `./oliva slot <slot>
<state>`: absent ↔ default for queue, realtime, scheduler, frontend; everything else refused with the reason.
- A transition first prints what it will do (files, variables, services, profile, volumes) and asks.
- absent → default: materializes exactly what a born-with app has at the local version, from `oliva-upstream`'s
  tag (`git show vX.Y.Z:<path>`); no tag → refuses naming `git fetch oliva-upstream --tags` (R17). Then the
  marker, the state file, `env init` for the slot's secrets, the profile.
- default → absent: refuses on evidence of use (async routes, Mercure references in `src`, a non-empty crontab,
  app edits in the slot's paths compared with the tag), naming the file; else stops and removes the slot's
  containers, removes the paths, and says which volume it leaves and how to delete it (N15).
- doctor: running orphan containers of the project → named, with the fix.
- Proof: add the queue later → `git ls-files` and `config` identical to a born-with app; remove the frontend
  with an edit → refused naming the file.
- 💥: a transition followed by a plain `docker compose up -d` (no `slot`) leaves an orphan → doctor red; the tag
  missing → refused, nothing written; the evidence check disabled → a used queue removed (must be caught by the
  test).

### Phase G — CI, docs, release

CI (Oliva's only, "nothing to do" in an app): one job for the test kind (birth from the checkout, conformance,
verify, the syncs v1 → v2 → v3, as `custom-backend` does; an official kind adds its own job when the open track
ships one, OS19) and one per combination class (births of the valid classes,
refusals of the invalid ones); the scaffolding probes stay in `compose-ends`. Measure the tree's growth from the
kinds (R20). Docs: agent guide (slots, states, `./oliva slot`), README, roadmap item 3 corrected (absent; no
shared-infra flag, OS13), the backend contract (what a kind is, none official yet, OS19), `UPGRADING.md` 1.15.0 (no action for an app already
on 1.14.2: the engine renders the state file; from 1.14.0/1.14.1, sync to `v1.14.2` first, else `init --adopt`;
a custom app's `.env.backend` is the app's from now on). Release with method item 7.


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
- **A0 — inventory** (`feat/scaffolding`, 2026-12-09; read-only, by grep on the tree at `93363bb`). 114 matching
  lines, ~70 decision sites in 14 files. Each site labelled with the capability it really asks (H2). This table
  drives A1–A2: a site missing here is a site A2 forgets.

  **Parsers of `.oliva-app` outside the reader** (H1 re-measured: **11**, not 8):

  | Site | Reads | Becomes |
  |---|---|---|
  | `oliva:126` (doctor, identity block) | `grep -qx 'backend=custom'` | `oliva_state backend` |
  | `oliva:185` `custom_backend()` (doctor; used at 187, 195, 216, 235, 259, 273) | `grep -qsx 'backend=custom'` | capability `slot_is_oliva_default backend` |
  | `scripts/lib/compose-layout.sh:52` `_cl_app_owned` | `grep -qx "$slot=custom"` | `slot_owned_by_app` |
  | `scripts/oliva/adopt-layout.sh:224` | `sed -n 's/^backend=//p' … '$p'` (last line wins, C10) | `slot_owned_by_app backend` |
  | `.github/workflows/ci.yml:43, 437, 562, 608, 655` | **five** copies of the same `sed`+`case` (608 without the `case`: an unknown value is "not custom") | one step sourcing the reader, its outputs reused |
  | identity fields, not slots: `oliva:117-118`, `verify.sh:162`, `init.sh:181, 193, 208` (`name=`), `compose-layout.sh:62, 74`, `init.sh:157` (`compose_layout=`) | | `oliva_marker_get <key>` in the reader (one parser for every key) |
  | writers: `init.sh:135, 147, 334, 335`, `adopt-layout.sh:517-519` | `echo … >> .oliva-app`, `sed -i` | `oliva_marker_set <key> <value>` (one writer: no duplicate lines, C10) |

  **Decisions, by the capability they ask:**

  | Capability | Sites |
  |---|---|
  | **Oliva's PHP** (`slot_is_oliva_default backend`: Doctrine, Symfony, composer, FrankenPHP, the default's JWT) | `verify.sh:99/118` (`step_default`), `:275` (migrations), `:314`, `:430` (ci-build); `deps.sh:38-43` `php_backend` and its 11 uses; `env-check.sh:339, 522, 821, 839, 849, 858, 930, 944, 958`; `env.sh:333, 447` (JWT dir); `sync.sh:404-414` (composer locks); `upgrade-guards.sh:51` (+58, 103: FrankenPHP guards); doctor's six `custom_backend` uses; CI's PHP steps |
  | **The app owns the slot's paths** (`slot_owned_by_app`) | `sync.sh:124` (slot rule), `compose-layout.sh:52`, `adopt-layout.sh:224, 275, 368, 413`, `layer-guard.sh:182` (whose `compose/backend/dev.yml` is Oliva's), CI `:608` (which dirs are Oliva's for the pipe lint) |
  | **Tested from outside** (`slot_tested_from_outside`: card, conformance) | `verify.sh:433` (conformance step), `:440`; `backend-slot.sh:154` `backend_card_guard` (both deploys); `env-check.sh:602` (no Doctrine URL rules), `:987, 998` |
  | **What the backend supports** (card declarations today; R6's capability data) | `queue-guard.sh:131` (`Uses queues`), `:270` (`Publishes realtime`) |
  | **Which manifest rows apply** (B3's skip, today only custom) | `env.sh:250, 391`, `env-check.sh:379, 482` |
  | **Validation** (C9/C10) | `sync.sh:140, 272` (`oliva_slot_states`), `verify.sh:99`, `deps.sh:40`, `env.sh:249, 390`, `env-check.sh:378` (each `die`s on an unknown value) |
  | **Notes by slot** (UPGRADING actions tagged per slot) | `sync.sh:219`, `upgrade-guards.sh:162` |
  | **Birth and adopt** | `init.sh:64-67, 127-135, 178-186, 224, 254, 265, 316-334, 354` |
  | **Display** | `oliva:126-127`, `verify.sh:168`, init's messages |

  **Found, a silent-default pattern (seven sites):** `[[ "$(oliva_slot backend 2>/dev/null)" == custom ]]` in
  `queue-guard.sh:131, 270`, `layer-guard.sh:182`, `upgrade-guards.sh:51`, `backend-slot.sh:154`, plus doctor's
  `grep` and CI's `:608`: an unreadable or unknown value (`backend=fastapl`) is swallowed and taken as the
  default. *Read, not measured:* the deploys and `verify` stop earlier (`env check` and `verify.sh:99` call the
  reader without `2>/dev/null` and die), so today it is masked there; `doctor` never stops and would run
  `bin/console` against a custom backend. A2 adds a grep test: no call to the reader with its error discarded;
  A3's 💥 `backend=fastapl` runs doctor too.

  **For A1:** the reader needs, besides `oliva_state`/capabilities, `oliva_marker_get` and `oliva_marker_set`
  (seven writers and six identity reads today). The card declarations (`Uses queues`, `Publishes realtime`,
  `Runs scheduled tasks`) are already the custom state's capability source: R6 reuses them, nothing new to parse.
- **A1 — the one reader** (`feat/scaffolding`, 2026-12-09). `scripts/lib/slot-state.sh` (self-contained, sourced
  by `backend-slot.sh`) and `scripts/oliva/slot-states.txt` (slots, their states, the default backend's
  capabilities). `oliva_marker_check` validates every line: not `key=value`, a duplicate, a key that is
  neither a slot nor an identity key (`name born_on adopted_on date compose_layout`, from the three real
  apps' markers, read-only), a state the slot does not take (kinds listed from `scripts/oliva/kinds/<slot>/`),
  an unreadable marker or data file → an error naming it, rc 1; under `set -e` every error is printed before
  the caller stops (`_ss_msg` prints, callers return). `oliva_state`/`oliva_states`; capabilities
  `slot_present`, `slot_is_oliva_default`, `slot_owned_by_app`, `slot_tested_from_outside` (rc 2 on an
  unreadable marker, never a yes/no); `backend_can` (default from data, a kind from its `kind.txt`, custom
  from the card's declarations: `pending` → 2; `needs-database` for custom is assumed yes until the card
  declares it, which keeps C4 on the safe side). One writer, `oliva_marker_set`: refuses over a broken marker,
  validates the result before it lands, keeps 644, leaves no temp file. `oliva_slot` now wraps the reader and
  answers `default|custom` only: any other state is refused out loud until A2 moves its callers.
  **Deferred to B7, on purpose:** `slot-paths.txt`'s two lists and joint rows (they change what the sync
  does, and phase A changes nothing). Proof: `tests/slot-state.sh` (36 assertions, ~2 s). 💥 product
  mutations, each alone, each red: no duplicate check (red on the message; `get` still refuses duplicates:
  a second barrier); no readability check (red on the message; `pipefail` still fails the read: a second
  barrier); the wrapper accepting every state; the writer not validating; no `chmod 644` (mode 600);
  `oliva_state` swallowing the check (`fastapl` read as default, `slot_present` answering 0); kinds not
  listed (an unknown kind accepted); a card's `pending` read as no. **Regressions caught by the battery and
  fixed in the tests, not the product:** `sync-slot-rule` copies a fixed machinery list (the two new files
  added); `sync-handoff` planted an unknown slot `bogus` in the app's `slot-paths.txt` to see which data the
  engine reads — the reader now refuses an unknown slot, which is right, so the marker became a bogus path
  under `backend` and the trace records paths (its 💥 still tells the two data sources apart). Battery
  green: slot-state, sync-slot-rule (48), sync-handoff (30), slot-ownership, init-custom, custom-guards,
  compose-layout, adopt-layout, deps-slot, layer-guard (77), env-secrets (90), verify-slot (72, docker, free
  ports). Shellcheck clean on the new library.
- **A2 — every decision through the reader** (`feat/scaffolding`, 2026-12-09, nine commits, one per tool).
  doctor, verify, deps, env/env-check, sync/upgrade-guards, the queue, layer and compose-layout guards,
  init/adopt and CI ask capabilities (`slot_is_oliva_default`: Oliva's PHP; `slot_tested_from_outside`: the
  card and conformance; `slot_owned_by_app`: the slot rule, "your own backend") and print the state's name
  where they used to print "custom". Every write of `.oliva-app` goes through `oliva_marker_set` (birth,
  `--backend=custom`, the layout line). `oliva_slot`/`oliva_slot_states` removed (no caller left). **Found
  while measuring, fixed:** doctor and verify on `backend=fastapl` ran the default's PHP checks (doctor) or
  passed (compose-layout read one key only); `queue-guard.sh` relied on its caller having sourced the reader
  (a missing function in an `if` is 127, read as the default's path, silently) — it sources it now, and so do
  the four tools that got it transitively; with no kind installed the valid list printed the word `kind` (A1).
  Proof: the grep guards in `tests/slot-state.sh` (no reader or writer of the marker outside the reader, no
  reader call with its error discarded unless the line names where it is shown, no decision by a state's name,
  every caller sources the reader, `oliva_slot` gone, the scan covering ≥ 25 files). Each proven red by a
  planted violation (G1–G8 and the source check). **The scan's first version caught 2 of 6:** its globs
  expanded in the test's temp dir and scanned nothing; the file-count assertion now stops that. 💥 product:
  `slot_owned_by_app` answering no for custom → `sync-slot-rule` red (16 failures); the A1 fix reverted →
  `slot-state` red. An unreadable marker against each moved tool: env check/init, deps, verify, compose-layout,
  adopt stop naming the line; doctor SKIPs every backend check. Battery green: slot-state (38), sync-slot-rule
  (48), sync-handoff (30), slot-ownership (29), init-custom (38), custom-guards (37), compose-layout (66),
  adopt-layout (59), deps-slot (23), layer-guard (77), env-secrets (90), verify-slot (72, docker). Shellcheck
  (docker image; it is not installed on this host, so A1's "clean" is re-proven here): no warning that `main`
  does not already have. actionlint: no new finding. CI on GitHub: run 48367815299, 16 jobs green (the custom-backend control included).
- **A3 — the rules** (`feat/scaffolding`, 2026-12-09). `oliva_states_check` in the reader: the marker
  (C9, C10, and C1 through the data: the gateway has one state), then C2–C7 over the capabilities; C8 stays a
  birth check (`--demo` is not in the marker; `init` already refuses it with `custom`). Called by doctor (the
  app line: `slots: …` or the refusals), verify (first step `states`; red stops verify, and it runs even when
  `OLIVA_VERIFY_ONLY` leaves it out), both deploys before the compose layout and `down` (`DEPLOY ABORTED: the
  slots…`), and CI's slot step (refusal → `::error`, notice → `::notice`). Messages name the evidence and the
  fix, never a rule number (OS15). **Found while measuring, fixed:** since A1 the reader accepted states no
  tool runs (`database=absent` → valid, while the dev stack still started `database`, silently). Now
  `slot-states.txt` lists them as `pending` and they are refused ("knows the state but does not run it yet");
  phase B removes each line as the state lands. A rule whose only fix is a pending state (a custom card's
  `Uses queues: no` with the queue slot present) is announced, not refused, and becomes a refusal by itself
  when the line goes. C6 has a capability of its own, `publishes-through-database` (the default: yes; custom:
  no; a kind: its `kind.txt`). The check loads the card reader itself: without it a custom card's `no` would
  read as "not declared" and pass. verify read the backend's state before its first step and died there on a
  typo; it now reads it after `states`. Proof: `tests/slot-state.sh` (+25: every pending state, each rule
  with phase B simulated, custom yes/no/pending, a kind as evidence, no rule number in any message) and
  `tests/states-check.sh` (new, 50, ~1 min, docker): apps born from the tree, each broken marker alone
  (pending, typo, duplicate, unknown slot, gateway absent, both absent, tied slots, no database, realtime
  through a table, custom queue, custom cron) red in doctor, verify (first step, stopped), `deploy.sh` and
  `deploy-staging.sh` (before the compose layout and the build); a sentinel service of the project still
  running after the refused deploys, **with a control** (a `down` of the project removes it). The first
  sentinel (`docker run` with hand-made labels) was not something `down` removes: the control caught it, and
  the leftover then made the project guard refuse the next run; the sentinel is now a compose service, and
  the test removes whatever carries its run's names. Both added to CI (`compose-ends`). 💥 product, each alone,
  each red: the pending gate off; C2, C3, C4, C6 off; C5/C7 never refusing; the announcement refusing; the card
  reader not loaded; C6 repeating C4's fix; a card's `pending` read as no; the queue left out of the loop.
  Without the explicit marker check it stays green: `oliva_states` checks first and an empty read stops,
  a second barrier; with both removed a typo passes and the test is red. 💥 wiring, each red: either deploy
  without the check (and then the deploy really built and started the stack with `database=absent`: the
  risk, measured), verify without the step or going on after it, doctor on the marker check only. The three
  real apps' markers (copies): valid, silent. No compose file changed (`config` identical by construction).
  Not done: doctor/verify on synced copies of the three apps (they are on 1.14.x; deferred to B1, where
  compose changes and that proof matters). Battery green: slot-state (63), states-check (50), sync-slot-rule (48), sync-handoff (30), slot-ownership (29), init-custom (38), custom-guards (37), compose-layout (66), adopt-layout (59), deps-slot (23), layer-guard (77), env-secrets (90), verify-slot (72). Shellcheck: nothing new vs `main`. CI run 48379973996: 16 jobs green; slot-state and states-check held on both Compose ends (2.26.0 and the runner's).
- **B1 — compose by slot and joints, from the marker** (`feat/scaffolding`, 2026-12-09). Oliva's compose files
  split as OM8's `split.py` did, reviewed file by file against its output (headers rewritten: each says its
  slot, level, when it loads, that an app never edits it): root `compose.base.yml` (gateway, networks),
  `compose/<slot>/{base,dev,prod,shared,staging}.yml`, `compose/joints/{backend+database,backend+queue}/`; the
  three overlays removed. `compose-files.sh` builds every list from the marker (`oliva_slot_files`: per level
  the gateway, the present slots in marker order, the backend's dev extras, the joints with both ends,
  `compose.app.yml` last); `compose.yaml` includes only `compose.state.yml`, rendered by `oliva_render_state`
  (birth, `init --adopt`, the sync); `oliva_compose_views`' dev branch reads the same function, never
  `compose.yaml` (R2). `compose-layout`: layout 1.15.0 (OS17), the state file equal to its rendering (R11),
  absent slots' files must be missing (R13), the hash list = `compose.yaml` + `compose.base.yml` + every
  file under `compose/`. The 1.15.0 engine records the layout and renders the state after its merge
  (staged with a merge in progress, its own commit after a clean one); a 1.14.0/1.14.1 engine does not (N14),
  and the guard names `init --adopt`, which gained the 1.14.0 → 1.15.0 path. **Found while measuring, fixed:**
  R23 (a custom app would have owned Oliva's backend contract files: the slot path narrows to the backend's
  dev files); R24 (the worker's, the scheduler's and the scheduler-waits-for-the-database dev blocks are the
  backend's: `compose/backend/dev.<slot>[+<slot>].yml`, loaded while every slot named is present; birth writes
  three for a custom app and removes the default's extras; `init --adopt` splits a 1.13 custom override the
  same way) — the first run of the new test found a custom app with the default's `depends_on: database`; the
  sync's post-merge step died under `pipefail` on a destination older than 1.14.0 (`git show` of a missing
  file, rc 128 after the merge: `sync-slot-rule` red, 4 cases; fixed); adopt's prose said "1.15.0" where the
  layout it meant is 1.14.0; with the list now read from the marker, verify and both deploys built it before
  their `states`/slots check and stopped there on a broken marker, and `${a[-1]}` on the empty list is an
  expansion error that ends the shell: doctor (stderr hidden) printed **nothing** (`states-check` red, 16;
  fixed: no negative subscript, lists built after the check; 💥 each alone: the subscript back → doctor
  silent in 4 cases, the deploy's order back → 4 deploys red); **the same surface, point by point** (every caller of a list builder,
  every reader loop): a reader failing halfway (after the whole-marker check) left a partial view, because
  `< <(oliva_states)` loses the status — `oliva_slot_files` built a 9-line list without the slot that failed,
  and `oliva_states_check` (A3) returned 0 for a failure on any slot from `frontend` on; the scripts run under
  `set -u`, which made it fail by accident, but CI's slot step calls it from `bash -c` without it (fixed: every
  reader output captured whole with its status, in compose-files, slot-state, conformance; 💥 each alone: the
  old loop in `oliva_slot_files` → 4 red, in `oliva_states_check` → red on 6 of 7 slots, the test runs with
  `set +u` as CI does); `adopt`'s proof compared a stack it could not list against `config` with no `-f` (dev)
  (now it stops, naming it); the layout guard went green when the state's rendering failed (now red); a file
  under `compose/` no stack loads (a misspelt `dev.<slot>.yml`, a joint or a directory of the app's own) was
  silent (now red, named; a custom backend's own `dev.<slot>[+<slot>].yml` for slots that exist is accepted,
  and asks for the state to be rendered again); `down.sh` refuses a broken marker (loud, names the cause); a test harness picked the wrong sync branch (`chore/oliva-sync-1.9.0` sorts after
  `1.14.2`): caught because two real-app copies did not cross, not a product fault. Proof: `tests/compose-slots.sh`
  (new, ~4 min, no containers; replaces the OM8 probe in CI `compose-ends`, which now fetches tags): identity
  of the four stacks with v1.14.2 (all profiles and default ones), dev also by a bare `docker compose` from the
  root, `backend/` and `/`; a custom app's four stacks; the matrix, 33 combinations × 4 stacks + bare dev, phase
  B simulated in the copy's data; the layout guard on a queue-absent app (control green in guard, doctor,
  verify, deploy; then red in all four); the crossing by sync for a default and a custom app (layout recorded,
  committed, guard green, stacks identical, the custom app's `dev.yml` untouched, Oliva's contract files
  received); N14 (1.14.1 jumping: red naming `init --adopt`, green after); R9 (three byte-equal
  `x-backend-build` copies). 💥 each alone, each red: `worker` moved into `compose/backend/base.yml` (16 of 33
  combinations invalid); a file-relative path in a nested file (identity red); the state file hand-edited with
  `queue=absent` and an absent slot's file left in place (guard, doctor, verify, deploy before its build); one
  `x-backend-build` copy edited (R9 and identity); `oliva_compose_views` parsing `compose.yaml` again
  (`layer-guard` red, 6 cases); the sync not rendering (6 assertions); the default's dev extra in a custom app
  (identity). **The three real apps** (copies `cp -a` with `.git`, renamed: other project names, never their
  volumes; their own 1.14.0 engine → `v1.14.2` → a test 1.15.0 cut over v1.14.2, handed off): all three clean,
  rc 0, layout recorded and committed by the sync; the four stacks of each identical to its pre-sync commit
  with the same env files; doctor "on the 1.15.0 compose layout", `slots:` all default, no new warning but the
  `.env.staging` the copies needed (staging lives on the hosts) and the pending `[decision]`; verify
  `compose-layout`, `layer` green. crypto-pulse merged by its old engine straight (N14, real): guard red naming
  `init --adopt`, a bare `docker compose` fails loudly (no silent stack), `init --adopt` → green, stacks
  identical. None of the three names a 1.14 overlay in its own files (their READMEs name the pre-1.14
  `docker-compose*.yml`, stale since 1.14.0: their identity, not Oliva's). Not measured: each app's `env init
  --staging` also rewrote the copy's `.env` (no volume under the renamed project: gotcha 64's signal; on the
  real app the volume exists). Two live cases (`app-layer-live` L13, `gateway-upstreams-live` L2) failed on
  this machine only because production publishes `80:80` (unchanged from 1.14.2) and crypto-pulse's real dev
  stack holds :80; on a copy where only that port and the probe's URL changed, both green (43, 21).
  Battery green on the final tree: slot-state (63), compose-layout (129), compose-slots (68), states-check (50),
  init-custom (38), custom-guards (37), layer-guard (77), adopt-layout (60), sync-slot-rule (48), slot-ownership
  (30), sync-handoff (30), env-secrets (90), bind-mounts (35), ci-helpers (28), deps-slot (23), gateway-upstreams
  (50), verify-slot (72); image-gate (23), probes (13), image-identity (15), shared-names-live (22),
  staging-secrets-live (22). shellcheck: nothing new against `main`; actionlint: the two SC2046 already there.
  **CI on the branch was red** (run 48405987590, both Compose ends, `compose-slots` crossing): the 1.15.0 sync
  died with 141 after creating its branch, silent. `upgrade_notes` (1.1.0) pipes `git show` into an awk that
  exits at the local version's section; the 92 KB UPGRADING.md of 1.15.0 is past the pipe buffer, so `git show`
  got SIGPIPE and `pipefail` ended the sync (a race: the local battery passed). The CI check (X37) reads one
  line; the `exit` was on another line of the program (X46). Fixed: captured first; a whole-program search
  found no other case (one in a test, also fixed); CI `shell-pipes` gains a whole-program step (red on the
  commit before, green after); `sync-slot-rule` S10 (~1 MB document: the old function 141 three times out of
  three, the new one right; same notes as before on three real ranges). The fix showed what the 141 hid:
  with a local version the document does not have (ahead of the ref), the notes were the whole history;
  now sections are compared as versions (identical output for every version the document has, 0.0.0
  included; ahead: none; S10's control prints the history with the old function).
  **An incident of the harness, not of the product (X47):** a rerun of `sync-slot-rule` on a directory used
  before committed three test commits into this checkout (an app that could not be cloned left an empty
  variable: `git -C ""` and `cd ""` act here), sweeping the uncommitted fixes into one and setting
  `OLIVA_VERSION` to 9.9.9 in another; not pushed, found because a later test read 9.9.9. Repaired by hand
  (reset to the pushed commit keeping the files, the two version files from it, the three branches and four
  logs removed; the swept files byte-equal to what had been committed). Every test that takes a work
  directory now refuses a used or in-repo one and fails when it changed the checkout (`tests/lib/workdir.sh`);
  reproduced on a copy before and after.
  **CI's second run (48429961649) was red on N14 only:** 1.14.1's own engine syncing to 1.15.0 died the same
  way, before merging (the N14 control only checked that nothing rendered, true also with no merge: it now
  asserts the merge). Measured: git decides it, not the machine's speed or awk (git 2.56: 40/40 deaths past
  64 KB, 0/40 under 48 KB; git 2.43 here: never). Every released engine has the pattern and UPGRADING.md is
  past 64 KB since v1.12.0. Fixed for every engine that crosses to 1.15.0 or later: sections before 1.12.0
  moved unchanged to `UPGRADING-archive.md` (32 KB left), read by the new `upgrade_notes` and
  `pending_upgrade_actions` (same notes for 8 versions, same pending actions for 4 acked versions × 2 place
  sets; 💥 without the archive the pending list drops 47 → 22 lines), `release.sh` refuses past 48 KB (💥 51 KB
  → refused), the 1.15.0 note no longer sends 1.14.0/1.14.1 through 1.14.2 (whose 87 KB notes kill their
  engines with a recent git; a tag cannot change).
  **CI green** on the branch after the archive (run 48435020645, 17 jobs, N14 included on git 2.56).
- **B2 — the gateway by slot** (`feat/scaffolding`, 2026-12-09). OM7 with R3, as designed: twelve snippets
  `gateway/slots/<slot>.<present|absent>[-external].caddy` (Oliva's, baked into the image, bind-mounted read-only in
  dev, in `owned-paths.txt`); the Caddyfile imports `<slot>.{$OLIVA_GATEWAY_<SLOT>:absent}{$OLIVA_GATEWAY_<SLOT>_EXTERNAL}`.
  Presence set only by `compose/{backend,realtime,frontend}/base.yml`; the `-external` suffix by `compose.base.yml`
  from `GATEWAY_*_UPSTREAM` and by `compose/gateway/staging.yml` from `STAGING_GATEWAY_*` (R3: never a presence
  there). An absent route answers 404 (JSON on `/api*`, `/health`, the hub's path), `handle_errors` kept. The six
  `OLIVA_GATEWAY_*` reserved in `layer-data.txt`.
  **Proof:** `tests/gateway-slots.sh` (56, live, CI `compose-ends` on both Compose ends): the 8 combinations of the
  three slots absent × dev, prod, shared, staging through each stack's real list into the real image, stubs of every
  slot always running (an absent route 404 with its container up, R22); the knobs present and absent on each stack,
  staging on its own (production's knob never reaches it); 💥 R3 (the presence in the gateway's staging file → `/api`
  404, seen); a typo and an empty state → the gateway refuses to start naming `slots/backend.presnt.caddy` /
  `backend..caddy`; the layer setting a state → refused, also with the backend absent and its files gone (phase B as
  it will be) while the app's `env.manifest` declares it; dev's bind mount and the gateway's own 502 JSON. Product
  mutations, each alone: Caddyfile back to an unconditional backend → 23 red; presence line gone → 22; no `-external`
  in the base → 3; no `COPY slots/` → 47 (every gateway down); the reservation gone → 1 (first not seen: the
  simulation kept the absent slot's files; fixed to remove them, then seen); staging's own suffix gone → 4; dev's
  bind gone → 1. Identity with v1.14.2/1.13.2 (`compose-slots`, `slot-ownership`) now leaves out exactly B2's
  additions (`tests/lib/canon-b2.py`) and asserts them: the six variables, three `present`, three empty, nothing else.
  **Found while proving it:** `./oliva conformance` starts Oliva's gateway image outside any stack list, so its
  gateways had no presence: K1/K10 red (404). Fixed (`conformance.compose.yml`: the backend present); probes 13/13,
  verify-slot 72/72. The test's first run on a clean tree (CI) would have failed on an empty `git apply`: fixed.
  Battery: compose-layout 129, compose-slots 72, slot-ownership 30, adopt-layout 60, layer-guard 77, env-secrets
  90, gateway-upstreams 50, states-check 50, image-identity 15, probes 13, shared-names-live 22,
  staging-secrets-live 22, verify-slot 72, the rest unchanged; `gateway-upstreams-live` (21) and `app-layer-live`
  (43) on a copy with production's port moved (crypto-pulse holds :80 here).
  **CI green** (run 48446270584; `gateway-slots` on Compose 2.26.0 and the runner's).
- **B3 — the environment of an absent slot** (`feat/scaffolding`, 2026-12-09). `oliva_manifest_skip_slots`
  (`env-check.sh`, through the reader's `slot_present`/`slot_is_oliva_default`, no state name compared): every
  absent slot, plus the backend when it is not Oliva's default; `env init`, `env init --staging` and `env check`
  (with it the tracked-file scan, the by-value secrets and the staging checks, which read the same rows) use it.
  `env check` says once per absent slot, in the full report only, which variables it leaves (`queue  absent: its
  variables are not read nor generated (RABBITMQ_USER RABBITMQ_PASSWORD RABBITMQ_DSN)`); no key pair and no
  `secrets/jwt`(`-staging`) with the backend absent (R15). `.env.example` unchanged.
  **Not as designed (found by reading, then run):** realtime absent under Oliva's default backend keeps its Mercure
  keys demanded. That backend signs Mercure tokens with `MERCURE_JWT_SECRET` hub or not, and its entrypoint refuses
  a placeholder in production: the runbook's "realtime absent → no Mercure key generated" would have made a
  default-backend app without a hub refuse to start in production. The test runs the entrypoint itself (rc 1, "is a
  placeholder"). Under a backend that is absent or not the default, realtime's rows are skipped as designed.
  **Found while proving it:** with the backend absent no row of Oliva's manifest is left, and a `while read` on an
  empty here-string reads one empty line: `env check` crashed (`REPLACED: bad array subscript`). The eleven row
  loops of `env.sh`/`env-check.sh` now skip an empty row. A first version discarded the reader's error
  (`2>/dev/null`) and compared a state's name: `tests/slot-state.sh` (A2's scan) was red; rewritten.
  **Proof:** `tests/env-absent.sh` (27, about a minute, CI `compose-ends`), every profile on (a slot present but
  off is silent, as before: the skip must hold with the profile on): control with every slot (secrets and both pairs
  generated, green on dev/prod/staging, 💥 a placeholder `RABBITMQ_PASSWORD` red); queue absent (not generated,
  green with the template's placeholder, said once, a deploy's quiet run says nothing); realtime absent (keys kept,
  💥 a placeholder red, 💥 the entrypoint refuses it); backend absent with its slots (none generated, no key
  directory, green with `GATEWAY_BACKEND_UPSTREAM` unset (R7) and with an external API); frontend absent (the skip
  is exactly `frontend`, 💥 a placeholder `APP_SECRET` with the backend present stays red). Product mutations, each
  alone: the skip widened to the backend → 11 red; absent slots not skipped → 8; realtime's exception gone → 3;
  the key pair made with no backend → 1; one loop's empty-row guard gone → 3 (the crash); `env init` on the old
  skip → 3; the absent line not printed → 4.
  **CI green** (run 48453596337; `env-absent` on Compose 2.26.0 and the runner's). Found in B4: the absent line
  printed the names twice (`${names:-…}` expands to the names) and realtime appeared twice (`default ok` and absent);
  the test's grep was not anchored. Fixed with B4; the anchored test is red on B3's code (run), green on the fix.
- **B4 — every check on an absent slot** (`feat/scaffolding`, 2026-12-10). `verify`: `step_present <slot>` (health,
  migrations, tests, gate), `step_default` says `SKIP (backend absent)` (never "outside Oliva's net"), mercure
  `SKIP (realtime absent)`, prod-build names only present services, ci-build skipped; the gateway step asserts an
  absent route's own 404 (JSON on `/health`), and says "not checked" when a knob sends it elsewhere (read from
  `OLIVA_GATEWAY_<SLOT>_EXTERNAL`: `GATEWAY_*_UPSTREAM` always resolves to Oliva's default, so it says nothing —
  the first version read it and silently skipped every 404; caught by the run, then by mutation M4). Guards: queue
  (async routes) and realtime (Mercure in `backend/src`, R8) with the slot absent → red naming `./oliva slot <slot>
  default` (the command lands in phase F, before 1.15.0 ships); a crontab task with the scheduler absent → red in
  verify's queue step and in the deploys' cron guard. `doctor`: `SKIP (backend absent)` on its backend checks.
  Deploys: image gate `SKIP (backend absent)` (in `image-gate.sh`, the reader's error stops it), staging's seeding
  skipped out loud, a failed `up` shows only existing services' logs (read after the slots' check).
  **Runbook corrections, found by running:** (1) `require_repo_root` demanded `backend/` and `frontend/`: every
  Oliva command died in an app without one ("run this from the project's root"); now the compose file and
  `scripts/oliva/`. (2) The scheduler absent must NOT remove `backend/scheduler/` — `backend/Dockerfile` COPYs its
  crontab (the build failed: "/scheduler/crontab: not found"); the table says so now. (3) A queue, scheduler or
  database absent also removes the backend's dev files for it (`compose/backend/dev.queue.yml`,
  `dev.scheduler*.yml`, `dev.*+database.yml`): the layout guard demanded it; the table says so. B6 inherits the
  corrected list; `tests/lib/absent.sh` simulates it (with `secrets/jwt*` for the backend) until then.
  **Proof:** `tests/absent-live.sh` (41, about 25 minutes, CI job `absent-slots`): three classes (frontend only;
  API only; the default backend alone) through the full `verify` (every step PASS or SKIP with its exact reason),
  fe's doctor, 💥 an absent snippet answering 200 (fe and api: gateway red, the mutation asserted applied — the
  first version's `sed` did not apply and the test did not notice: fixed), a knob (said, not judged), 💥 R8
  (LiveController restored), 💥 an async route, 💥 a crontab task, the control; fe and api deployed in the
  shared-infra simulation (gate SKIP, `/health` 404 JSON and `/` 200 from proxy_net; api's gate ran), fe's staging
  (seeding SKIP). Product mutations, each alone with its control (the probe on the unmutated tree says not seen):
  `step_present` gone from health → seen (the runbook's 💥); the absent branch of `step_default` → seen; the gate's
  skip → seen; `gw_knob` on `GATEWAY_*_UPSTREAM` → seen; R8's absent branch → seen; the cron check out of verify →
  seen; the root check back to backend/frontend → seen; the seed skip → seen (control first red: the harness had no
  `.env.staging`, then an uppercase project name; both fixed, control clean).
  **Found while proving it:** `tests/gateway-slots.sh` leaked its dev gateway on every green run (the success path
  removed `$WORK` before the EXIT trap's `cd "$A" && compose down`): five stacks left up, one holding a port a later
  test needed. Cleanup now by the project's label. `cron-guard.sh` called the reader without loading it (A2's scan
  red; a missing reader would have read as "present"): it sources it. `adopt-layout`'s skip list did not know
  `step_present` lines: fixed.
  **CI red, then fixed (run 48463714337):** `absent-slots` failed V2 and V3 (6 assertions), the only classes running the default
  backend's **dev** stack; fe and the deploys (production runs as root) passed. Reproduced (measured): the same born `api`
  and the full `verify` with `HOST_UID=1001` against a checkout owned by 1000 → `migrate` exit 1, `FAIL up` and every
  backend step after it; the control with the owner's uid → green. GitHub's runner is not uid 1000; `vrun` passed no
  `HOST_UID` (ci.yml's `tests` job and `tests/app-layer/ci.sh` do). Fixed in the test: `vrun` passes `id -u`/`id -g`.
  Two holes of the test found on the way: "no step red" held on a verify that died before its summary (shown on the
  real log cut before it: old predicate PASS, new FAIL; it was also piped into `grep -q` under pipefail, #68), now
  `no_red` captures and demands a summary; a red printed nothing of verify's output in CI, now each run's summary
  (or its log's end) and each deploy's tail are dumped. absent-live 41/41 locally. The product side is friction T11
  (`env init` does not write `HOST_UID`; `doctor` cannot see the mismatch while the backend never starts): open.
- **B5 — `deps.sh` on an absent slot** (`feat/scaffolding`, 2026-12-10). `dep_absent <slot>` (the reader's
  `slot_present`; its error counts as present, so a missing file is loud) in `deps.sh`; `report`, `audit`, `update`
  and `scan-images` check the marker first (`deps_marker_ok`). Base images: the Dockerfiles of the present slots only,
  each read on its own, the compose images of the files in the tree (an absent slot's are removed with it; the layout
  guard is red otherwise); one line says what is absent (`SKIP  absent: queue realtime`). EOL: nodejs, postgresql,
  rabbitmq `SKIP (<slot> absent)`; php/symfony, composer, runtime `SKIP (backend absent)` (`skip_php` said "backend=absent:
  outside Oliva's net"); yarn (`report`, `audit`, its summary row, `update`) `SKIP (frontend absent)`. supercronic still
  reported with the scheduler absent while the backend is the default (OS18: its image carries it). `run_yarn` reads its
  image first (no `docker run ""`, P2's class).
  **Found by measuring before writing (a probe on three absent apps, the old code):** the runbook expected noise; the
  real failure was worse. `base_images` ran one `awk` over the four Dockerfiles: at the first missing one awk exited 2
  and `set -e` ended the group before the compose images' `grep`. Trivy was handed only part of the **present** slots'
  images, rc 0: lean (database present) without pgvector; api without caddy, mercure, pgvector, rabbitmq; fe nothing.
  No app can be born with an absent slot yet (B6), so no app was exposed. Also: `report` cut silently (the last line
  of `report_eol` was `[[ -n "$rabbit" ]] && …`, rc 1 with the queue absent; `sc_cur=$(awk … backend/Dockerfile)` with
  the backend absent); a false `⛔ no hay frontend/yarn.lock` with the frontend absent; postgresql's EOL reported with
  the database absent; `audit` reported "yarn audit reporta CVEs" from `docker run ""`. A present slot whose Dockerfile
  is missing is now red, naming the file; the scan still scans what it could and says the list is incomplete.
  **Proof:** `tests/deps-slot.sh` D6 (21, offline, about 15 s; 44 in the file): fe, api, lean against the default app
  (its six images): the exact image list and what Trivy is handed per class, the absent said once, each layer called
  as deps.sh's commands call it (set -e on, not under `if`/`||`, which turns set -e off in the function and would hide
  a silent cut: the first harness did exactly that, caught before running), audit's rows, 💥 a present slot's
  Dockerfile missing (base list rc 1 naming it, scan red, `run_yarn` refused, docker never run), a broken marker
  (scan-images stops, nothing scanned). Harness bugs found on the way, each fixed before trusting a result: `"$@"`
  inside a `check` expression is check's own arguments; D2/D4 leave the default app's `backend/Dockerfile` mutated (the
  control list came from it); an fe assertion expected yarn skipped with the frontend present. Product mutations, each
  alone on a copy, control clean first: the old single awk → 11 red; `run_yarn` without its image check → 1; `skip_php`
  without the absent branch → 2; `report_eol` ending on `[[ … ]] &&` → 3; `scan_images` dropping the base list's
  failure → 1 (a first version mutated only the loop's source while the failure was still captured above it: not seen,
  the mutation was wrong, redone); `report_yarn` without the skip → 1; `audit` running yarn with the frontend absent →
  1; scan-images without the marker check → 1; the absent line gone → 3.
  Battery (rc 0, no FAIL, nothing left running): slot-state 63, deps-slot 44, deps-base-images 5, ci-helpers 29,
  states-check 50, compose-layout 129, compose-slots 72, slot-ownership 30, adopt-layout 60, init-custom 38,
  custom-guards 37, sync-slot-rule 55, sync-handoff 30, env-secrets 91, env-absent 27, layer-guard 77, image-identity
  15, image-gate 23, probes 13, gateway-upstreams 50, bind-mounts 35, verify-slot 72, compose-semantics-probe (done),
  gateway-slots 56, absent-live 41. **Not run:** app-layer-live, gateway-upstreams-live, shared-names-live,
  staging-secrets-live (B5 adds no deploy guard and none of them reaches `deps.sh` or `run_yarn`).
- **B6 — birth flags** (`feat/scaffolding`, 2026-12-10). `./oliva init "Name" --<slot>=<state>` (or `--<slot> <state>`),
  one flag per slot read from `slot-states.txt`; `--backend=custom` unchanged. Order as specified: parse → the would-be
  marker written to a scratch directory as `your flags` and checked by `oliva_states_check` (`OLIVA_STATES_FIX=flags`
  phrases every fix as a flag: "leave out --database=absent", "add --queue=absent …"; a custom backend is checked
  against the template card) → only then anything written. C8 in `init`: `--demo` needs backend default, frontend
  default, realtime present. `--adopt` takes no slot flag but `--backend=custom`. Absent slots: the list moved to data,
  `scripts/oliva/slot-absent-paths.txt` (globs; its own file so a pre-1.15.0 engine never misreads slot-paths.txt),
  read by `oliva_absent_paths`, removed after the custom backend's files (so a custom `dev.queue.yml` goes with the
  queue); the README's Backend/Mercure hub/Database rows and `bin/console` lines follow. The `pending <slot> absent`
  lines are gone: absent runs; `frontend=custom` is the one pending state. `tests/lib/absent.sh` deleted: absent-live,
  deps-slot, env-absent are born with the flags (compared first: the flag births and the simulation differ only in
  `.oliva-app`, the README and `slot-states.txt`).
  **Decided by the maintainer (2026-12-10):** a profile only with an explicit flag (`--queue=default` → queues,
  `--realtime=default` → realtime, plus realtime-relay under the default backend, `--scheduler=default` → cron); with
  no flag a present opt-in slot stays off, so a default birth is unchanged. The runbook's "write the profiles of the
  present opt-in slots" is superseded. "Seed the scheduler's empty crontab": nothing to do, `backend/scheduler/crontab`
  is in the tree and stays (B4).
  **Found while proving it:** the N12 guard (frontend templates only for frontend=default) was dead code: the templates
  render before the absent removal, which takes `frontend/` whole; mutation M2 as first designed (the guard gone) was
  not seen. The guard was removed (N12 holds by order, said in a comment) and M2 redesigned (a render after the
  removal) → seen. Harness bugs, each fixed before trusting a result: `BRC` set inside `$( born … )` (subshell);
  `gone()` passed on literal paths that did not exist (a word with no glob character is not expanded, nullglob or
  not: every match is now tested to exist); a refused case that a mutation let through left the clone born and every
  later case red by contagion (the clone is cut again when it changed).
  **Proof:** `tests/birth-slots.sh` (66, about 35 s, a CI step next to env-absent): fe, api, lean, a
  custom backend with queue and scheduler absent, and the default: rc 0, the marker exactly the flags, every pattern
  of each absent slot gone from tree and git, `compose.state.yml` the marker's rendering, one commit, verify's static
  steps PASS=8; N12, R4/R15 (no `.env.backend`, no `secrets/jwt`), the crontab kept, the README by slot; profiles
  (none without a flag; each flag its own; a custom backend's realtime without the relay; `--demo` as before); 💥 15
  invalid combinations refused with nothing written (remotes, branch, HEAD, `git status --ignored`, `ls -A` identical)
  and the flag named; 💥 `--adopt --queue=absent`. Deployed in the simulation: absent-live's fe and api, now born with
  the flags. Product mutations, each alone on a copy, control clean: no removal → 19; M2 → 2; the check skipped → 15;
  fixes phrased as the marker → 5; C8's frontend clause gone → 1; the relay under a custom backend → 1; the queue profile
  on unless absent → 3; README unfiltered → 1; only `backend=custom` written to the marker → 9; `--adopt` taking any
  flag → 1; the data forgetting `dev.scheduler*.yml` → 3; forgetting `dev.queue.yml` → 3.
  Battery (rc 0, no FAIL): slot-state 62, deps-slot 44, deps-base-images 5, ci-helpers 29, states-check 50,
  compose-layout 129, compose-slots 72, slot-ownership 30, adopt-layout 60, init-custom 38, custom-guards 37,
  sync-slot-rule 55, sync-handoff 30, env-secrets 91, env-absent 27, layer-guard 77, image-identity 15, image-gate 23,
  probes 13, gateway-upstreams 50, bind-mounts 35, verify-slot 72, compose-semantics-probe (done), gateway-slots 56,
  birth-slots 66, absent-live 41. **Not run:** the four `*-live.sh` (B6 adds no deploy guard; `init`'s path is born in
  CI by the app-layer and custom-backend jobs).
  **CI red, then fixed (run 48611627588, 16/17):** job `custom-backend`, verify `FAIL states`: the control backend's
  card answers `Uses queues: no` / `Runs scheduled tasks: no`, and it was born `--backend=custom` with both present.
  Until B6 C5/C7 only announced that (absent was pending); with absent running they refuse, as designed. Not caught
  locally: the battery does not run `tests/custom-backend/ci.sh`. Fixed in the test (born `--queue=absent
  --scheduler=absent`, as its card says; ci.sh then CONFORMANT and verify green locally). The same red reaches any app
  born custom on 1.13/1.14 with such a card: UPGRADING 1.15.0 has the action `[merge, guard: states]` (answer `yes`, or
  `./oliva slot <slot> absent`: one more reason phase F lands before the release). No real app is custom (their markers
  checked, read only). Release's lint refused `guard: states` (it knew only steps written `step <id>` at a line's
  start; verify's is `else step states …`): the detector accepts that form; `birth-slots` asserts the lint passes
  (mutation: the old detector → seen; `stat` and `nope` still refused).
- **B7 — the sync keeps absent slots absent; `.env.backend` follows a custom backend** (`feat/scaffolding`,
  2026-12-10). The slot rule generalized: `keep_as_pre` (the custom rule's body, now shared) puts every path an
  absent slot covers (`slot-absent-paths.txt`, globs read as git pathspecs, from the ref being merged, else this
  checkout's) back as it was before the merge, existence included: absent stays absent; a modify/delete conflict
  there is settled and said (`── Absent slots: …  [queue=absent]  compose/queue (N file(s) changed upstream, left
  out)`). An absent slot the data names nothing for stops the sync (it would keep nothing, silently). `in_kept_slot`
  (custom or absent) replaces `in_custom_slot` in the drift report and the dependencies line. `sync.sh locks`: `SKIP
  yarn (frontend absent)` (closes B5's note), `SKIP composer (backend absent)`. `.env.backend` joins the custom list
  (R4); the backend contract and UPGRADING say so (no action).
  **Proof:** `tests/sync-slot-rule.sh` S11–S16 (77 in the file, about 3 minutes): apps born from this tree's release
  cut with the flags, synced to a synthetic 1.15.1 (handed off to its engine) that changes every slot's files and
  rewrites the layout's sums. S11 frontend-only: no conflict left, nothing of five absent slots back, each said, the
  frontend received its change, drift silent on them, compose-layout green. S12 API: no frontend back, the
  dependencies line without `yarn.lock`, `locks` rc 0 and `SKIP yarn`. S13 R4 replayed on a custom backend: the
  `.env.backend` conflict settled by the rule (before: `[MANUAL] combinar`), the app's file untouched. S14 control: a
  default app receives every change. S15 💥 the destination's engine with the absent list emptied: `compose/queue`
  comes back and compose-layout is red naming it (R13). S16 💥 the data naming nothing for the absent queue: the sync
  stops, saying so. Product mutations, each alone on a copy, control clean: drift custom-only → 1; the dependencies
  line custom-only → 1; locks without the frontend skip → 1; `.env.backend` out of the custom list → 3; `keep_as_pre`
  without restoring the pre-merge files → 6 (S2, S5, S6: a custom backend loses its own files); no data check → 1;
  the absent block not said → 1.
  **Found while proving it:** (1) A2's scan (`slot-state.sh`) went red on the first version: `oliva_state … 2>/dev/null`
  in the absent list; now the absent slots are read once with `oliva_states`, the error shown. (2) S15 as first
  written emptied the list before the data check, so the engine stopped on "names nothing" and the reappearance was
  never exercised (it passed on the aborted merge's conflict); the mutation now empties it after the check, and the
  test asserts the engine went past it. (3) The control of the mutation run failed once on `git show | grep -q` under
  pipefail (#68, four runs in parallel): read into a variable. (4) S14's "no absent block" matched B7's own UPGRADING
  bullet in the printed notes: anchored at the line's start. (5) S13 first demanded no `CONFLICT` in the log: git
  reports it, then the rule settles it; the assertion is "none left, settled by rule".
  Battery (rc 0 after the fixes above): every test of B6's list plus `tests/custom-backend/ci.sh` (32, now in the
  local battery: B6's CI red came from it) and sync-slot-rule 77; sync-handoff, slot-ownership, adopt-layout re-run
  after the last `sync.sh` change. **Not run:** the four `*-live.sh` (no deploy guard added).
- **B8 — the layer guard on absent slots** (`feat/scaffolding`, 2026-12-10). 🔍 first, as the step asks: the
  unchanged guard on the split layout was green (layer-guard 77 in B5–B7's batteries). **Measured before writing**, on
  born apps (frontend-only; queue absent): a whole service named `backend` in `compose.app.yml` with the backend absent
  was **green** (`+ backend  python:3.13-slim …`): the slot replaced through the layer, with no declaration, card or
  image gate. `backend: depends_on: pdf`, an app service `depends_on: [backend]`, `worker:` and `rabbitmq:` keys with the
  queue absent were red, but with Compose's words only ("has neither an image nor a build context", "depends on
  undefined service"), naming no slot and no fix. Now: a service the layer adds under one of Oliva's service names
  (`slot-services.txt`) is refused; a `config` failure whose service is one of Oliva's names is translated (both
  `compose.app.yml` and `compose.override.yml`): the absent slot named (its own slot when absent, else the absent ones
  it needs: `worker` → the queue), with the fix (`./oliva slot <slot> default` for queue, realtime, scheduler,
  frontend; "chosen at birth" for the backend and the database, OS15). Any other Compose error is passed as before.
  `OLIVA_GATEWAY_*` reserved: done in B2 (layer-data `var` lines), unchanged. `layer-guard.sh` now sources the reader
  itself (A2).
  **Proof:** `tests/layer-guard.sh` B8 (10, 87 in the file): the runbook's 💥 (`backend: depends_on: pdf`, dev and
  prod), the reverse dependency, the whole service named `backend`, the same in `compose.override.yml`, `worker` and
  `rabbitmq` with the queue absent, each refused for its reason and never with Compose's words; controls: an app
  service in the frontend-only app passes; a `depends_on` on a name that is not Oliva's keeps Compose's error. Product
  mutations, each alone, control clean: the app file's translation gone → 6; the name check gone → 1; the override's
  translation gone → 1; `depends_on` not recognized → 2; the fix naming every absent slot → 6; every unresolved name
  treated as Oliva's → 1 (the control).
  Battery (rc 0, no FAIL, 27 tests): as B7's, layer-guard 87. **Not run:** the four `*-live.sh` (the deploys call the
  same `layer_guard`; no new deploy step).
  **End of phase B.** Phase B's steps B1–B8 done. Next, as the runbook orders: OM11, then the release split (OS11):
  whether 1.15.0 ships A+B (+F, which the guards and UPGRADING already name, +G) and the kind mechanism (C) goes to
  1.16.0.
- **OM11 — the three apps across the hand-off** (2026-12-10). `cp -a` copies (with `.git`; renamed, so a new
  project name and new volumes, #64; checked by `config`'s `name:` before anything ran; `origin` removed) of the three
  apps, all on **1.14.0** (not 1.14.2 as this runbook assumed), against a simulated upstream: this branch with
  `OLIVA_VERSION=1.15.0`, cut onto `release` by `release.sh`'s own `cut_release` (its audits skipped), tagged
  `v1.15.0`. A baseline `verify` on each copy first; the criterion is no red the baseline did not have. Ports per #69,
  `HOST_UID` the host's (#73). Script: the session's scratchpad `om11.sh`.
  | app | baseline 1.14.0 | A: → v1.14.2 (own engine) → `sync.sh start` (handed off to 1.15.0) | B: `sync.sh start` straight from 1.14.0 (N14) |
  |---|---|---|---|
  | first app | green (22 PASS) | both merges clean; hand-off announced; `compose.state.yml` rendered and committed, `compose_layout=1.15.0`, the 1.14.0 files gone, tree clean; verify identical to the baseline (+ `states`) | merge clean, no state file, layout 1.14.0; verify red, `compose-layout` first naming `./oliva init --adopt` (R11 holds); after it: identical to the baseline |
  | crypto-pulse | red `env` only (X44, its API keys), `OLIVA_VERIFY_SKIP=schema` as it runs | the same as the first app; verify red `env` only, as the baseline | the same; after `init --adopt`: red `env` only, as the baseline |
  | the third app | green | the same as the first app; verify green | the same; after `init --adopt`: green |
  No conflict anywhere; nothing left running (0 containers, 0 volumes of the copies); the three real apps untouched
  (clean trees, 1.14.0, same HEADs). **Found:** (1) **X48** (silent): the first run's syncs all said "nada para traer"
  with rc 0 and merged nothing: the copies had never fetched the tag `v1.14.2`, and `sync.sh start <ref>` reads an
  unknown ref as "up to date" (`(( $(git rev-list --count HEAD..ref) > 0 ))` on an empty count); the same line is in
  the current engine. The script now fetches the tags and checks that `OLIVA_VERSION` moved. (2) **X49** (loud,
  noisy): path B's verify shows 14 red steps, the fix named first but followed by a cascade (`php-version` even
  advises a `--force-recreate` that fixes nothing). Both recorded in the friction log and continued, per the rule.
- **X48 — a sync to a ref this repository does not have** (2026-12-10, `61b5fb9`, test `19cf3ef`). `require_ref` in
  `cmd_start`, before the hand-off: a ref that is not a commit stops the sync, nothing changed; a version tag names
  `git fetch oliva-upstream tag vX.Y.Z --no-tags`. Measured on the way: `git fetch <remote> release` (an explicit
  refspec with no destination) follows no tag (git 2.43, reproduced on a `cp -a` copy of the first app), so the
  sync never brings a version tag itself; the first version of the test created the tag before the app's clone and
  passed for the wrong reason (caught: the log showed a full sync). `tests/sync-handoff.sh` X48: 9 assertions;
  4 product mutations (no guard + the old line; no `require_ref`; no tag message; accepts anything), each seen with
  a clean control. CI green, run 48657850322 (17 jobs).
- **X49 — verify stops on a crossing left undone** (2026-12-10, CI green run 48661429394). `compose_layout_guard` sets `CL_STOP` for the layout
  line, a missing `compose.state.yml` or `compose.app.yml`; `verify` stops right after the step, as after `states`.
  `tests/verify-layout-stop.sh` (new, in CI): L1-L4 💥 stop before `env`, L5 an edited Oliva file is red and goes on,
  L6 the born app, L7 a run without the step. 5 product mutations each seen with a clean control. The first
  mutation run left a half-started stack (the mutant ran `up` on L3, :80 taken by another app's dev stack): removed,
  and the test now runs on its own ports and removes each case's project by label. Regressions green:
  compose-layout, adopt-layout, birth-slots, states-check, custom-guards.
- **Phase F — `./oliva slot`** (2026-12-10; `tests/slot-cmd.sh`, in CI: apps born in a clone of the branch cut as
  1.15.0 and tagged `v1.15.0`). **Design:** a move is made in the tree, judged by the checks `verify` runs (the states
  check, the compose layout; to absent also the slot's own guard: queue, realtime, cron) and undone whole when one is
  red, so no rule is written twice; one commit per move; `--yes` without a terminal; the tag of the app's version is
  required (R17, and X48: the sync does not fetch tags). What a birth gives is one list (`born_list`: the tag's files of
  the slot minus those of slots still absent, a custom backend's `dev.<slot>.yml` from its template, the starter pages
  rendered with the app's name) used both to write (to default) and to compare (to absent). `render` and the custom
  dev writer moved to `scripts/oliva/birth-lib.sh`, shared with `init`. The marker writer got `oliva_marker_unset`.
  - **F1** (`a866a27`): listing (state, meaning, profile on/off, the move), refusals with the reason (backend, database,
    gateway, other states, unknown slot, usage), the tag missing, a marker Oliva cannot read. 15 assertions, 4
    mutations seen (the 4th, the states check removed, was not seen until a broken-marker case was added). CI green,
    run 48663918893.
  - **F2** (`100f745`): absent → default. Six twins (moved vs born with it, the same name): **whole trees equal**
    (paths, modes, blobs, `.oliva-app` included) and `docker compose config` equal with the same `.env`; queue,
    realtime, scheduler, frontend; scheduler and queue under a custom backend. Found on the way: `git ls-tree`
    expands no glob (the slot data are globs: filtered in bash); the README differs on realtime (init drops the hub's
    row): the move does not edit the app's README and says so. The next sync brings the queue's changes to an app
    whose queue came back, and keeps it out of one where it is still absent. 9 mutations seen. CI green, run
    48669780425.
  - **F3** (`e593705`): default → absent. Four twins and back to default; the custom card answering `no` (C5 red
    until the move: **found** that the upfront states check blocked the very move that fixes it; now a move needs a
    readable marker only, the result is judged after, and C5/C7 name `./oliva slot <slot> absent`); refusals by
    evidence: an edited page, an added file, a crontab task (cron guard), an async message (queue guard), Mercure in
    `backend/src` (realtime guard), a card answering `yes` or `pending`; live: rabbitmq's container removed, its volume
    kept and named. **Found:** the marker written by a move had another line order than a birth (`set` appends):
    rewritten in birth order through the one writer; the realtime guard was run before the move's profile change and
    saw "relay with no hub": it now runs with the profiles the move leaves. A `while` feeding `xargs` under `pipefail`
    failed on its last non-matching file, silently (an array now). 7 mutations seen; the card check is only seen by
    the `pending` case (with `yes` the queue guard refuses too: two layers). CI green, run 48678000182.
  - **F4** (`cbe073b`; CI green, run 48680020126): `doctor` names the project's containers no stack (dev or prod, every profile) defines, with the fix. Proof:
    the move made in another checkout and pulled here, rabbitmq still running: named; none after `down
    --remove-orphans`. 1 mutation seen.
  - **Not reachable in 1.15.0, kept:** a slot's file of another slot still absent (`compose/joints/scheduler+database`
    with the database absent): a custom backend needs a database (C4) and no backend takes the scheduler with it (C3);
    it matters for the kinds (1.16.0).
- **Phase G — CI, docs, release 1.15.0** (2026-12-10). **G1** (`ef5b0c4`): `absent-slots` became a matrix, one job
  per combination class (fe, api, lean); `tests/absent-live.sh` picks them with `ABSENT_CLASSES` and refuses an
  unknown one (each class alone, measured: lean 9, fe 25 assertions; api in CI). **Docs** (`02a66cb`): roadmap item 3
  and its principle corrected (absent slots shipped; shared infra is not a birth flag, OS13; kinds in 1.16.0), the
  README's direction, the contract's absent row and what a kind is. **Audit** (2026-12-10): composer clean; the base
  images carry CVEs with a fix (measured: FrankenPHP 1.14.1 carries the same 172 as 1.14.0, 161 of them
  `linux-libc-dev`, all fixed by Debian: an `apt-get upgrade` in the build leaves 0; 15 Go `stdlib` in supercronic
  v0.2.46, v0.2.52 clean; Mercure v1.1.8 10 → 7). The cycle was deferred past the release by the maintainer; the 1.15.0
  notes say so ("Known, not fixed in this version"), and X50 records supercronic's unverified download. **Method item
  7 on the final code** (`217445c`): the battery, 29 tests, every one green; CI green (run 48692403625, 19 jobs); OM11
  again from a cut of the final code: the three apps cross on both paths with no red their baseline lacked, and the
  straight path stops on one red (`compose-layout`) before the adopt, X49 measured on the real apps. Merged to `main`
  (`9546f5f`); `release.sh 1.15.0` (composer audit clean, audit fresh, actions lint 0): `40ba7d9` on `main`, the
  `release` cut `b76effc`, tag `v1.15.0`. Pushed by the maintainer.
  **For B7:** `sync.sh locks` regenerates `frontend/yarn.lock` when Oliva's side has one (`git cat-file -e
  "$theirs:frontend/yarn.lock"`), so with the frontend absent it would call `run_yarn` (now refused, loudly): the slot
  rule must keep the frontend's lock out, and `locks` skip it.
- **Phase C, measurements** (2026-12-17/18, no product code).
  - **M1, the sync's flow:** with today's `git merge --no-ff` (a clean merge commits at once, the rules amend it), a
    conflict seeded by the kind rule leaves `UU` with no merge in progress: the amend fails (128), rerere records
    nothing, and the merge commit stays without the kind. With `--no-commit`, then the rules, then the commit: refused
    while anything is unmerged, recorded by rerere, two parents. `rerere.autoupdate`, which `sync.sh` turns on, stages
    a replayed resolution: C3 decides whether an owned file may skip the review that way.
  - **The slot rule and a kind:** an app with `backend=<kind>` synced to a version that changes the default backend
    gets the default's new files in `backend/`, with no conflict and no word: `slot_owned_by_app` is `custom` only.
  - **M2, the base** (`tests/scaffolding/kind-base/probe.py`: real merges with OM10's prototype, 17 situations, 7 ways;
    the kind has a rename, a delete, a binary and a rewritten file). Situations with a silent loss: evidence (OS21) 0,
    nearest 0, the merge base 3, exact matches 3, the app's tree 4, the marker alone 5, a receipt 6; with the evidence
    check mutated away, 5, and the probe is red. `nearest` refuses the app that rejected one big change; exact matches
    refuse a backport. **Known limit of OS21:** a false record plus one change of that version ported by hand passes,
    naming every file that lacks the rest. A record older than the files is not refused: it cost conflicts, no loss. The
    version lookup was checked on the real history, 1.13.0 to 1.15.1: the commit found on `release` is the tag's, and
    on `main` it has the same product files. Not measured: a kind of real size, and the rule inside `sync.sh`.
  - **M3, every reader of the backend's state** (twin apps on 1.15.1 with the control backend, one `custom`, one with a
    probe kind; real tools). With a card and the naive fix (`slot_owned_by_app` true for a kind), conformance and the
    whole `verify` are green: nothing in the stack itself needs a kind's name. **Silent:** the sync brings the
    default's files; `./oliva slot queue default` writes the default's `dev.queue.yml`, byte for byte, and every check
    is green if the kind has directories of the same names; under the naive fix nobody sees an edited kind file, nor
    `backend/` holding another backend (static steps): the fix is a list of the kind's own, not the app's ownership.
    **Loud but misleading:** listed in C4. **A dead end:** `kind.txt` without queues and a card saying yes: the states
    check asks for `./oliva slot queue absent`, which refuses.
  - **M4, compose:** the four stacks of the kind app resolve identical to the custom one's. A kind with no
    `dev.queue.yml` while the queue is present leaves a worker with no target and no image name, unsaid: refused at
    load (C1). The guard's prototype: clean, edited, missing, the default's file in its place, an extra file, the queue
    absent with and without its file, a kind incomplete, an edited `base.yml`, and custom and default as controls.
  - **M5, the lock** (real uv 0.14.0; a kind of three direct packages, an app with two of its own): OS24's rule
    receives every version of the kind and moves none of the app's; without "never below the app's" it took an app's
    fastapi from 0.116.1 down to 0.115.6, unsaid. Also seen: a package the kind adds, one it drops, one the app dropped;
    nothing to replay leaves the lock byte-identical; a failure (no network, an impossible pin) leaves it untouched,
    then beside a newer manifest, which `--locked` refuses and `--frozen` installs. The manifest itself conflicted when
    the app's line was next to the kind's: a person resolves it before `locks`. Not measured: other package managers, a
    lock holding two versions of one package, a kind of real size. **Open before the first official kind:** `deps.sh`
    skips a kind's packages as "outside Oliva's net" (phase E's).
