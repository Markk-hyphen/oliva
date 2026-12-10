# Epic — Official services: more than one supported kind per slot

> **Status:** planned (2026-12-05). Scope widened to the whole scaffolding (roadmap item 3): four
> states per slot — default, official kind, custom, absent — chosen at birth (OS10). Decisions
> OS6–OS11 taken; the runbook is [`E-official-services-runbook.md`](E-official-services-runbook.md)
> (1.14.2: the sync hand-off; 1.15.0: the state model, absent slots, the kind mechanism).
> **Scope cut (OS19, 2026-12-10):** no official kind ships with this epic; the FastAPI kind and its net
> are the first candidate of the open official-kinds track (roadmap), and the mechanism is proven by an
> executable test kind. Progress: the runbook's State line. · **Origin:** the
> backend-slot epic's phase C, which made every slot declared and tested from outside, and the
> maintainer's question that followed: now that nothing depends on anything, can Oliva offer more
> than one robust backend and frontend?

## The problem in one paragraph

Until phase C a slot had two states that mattered: Oliva's default, with its whole net (guards,
deps cycle, CVE audit, sync, CI), or a replacement nobody but the replacer stood behind. The net
was the reason: it read composer, PHP and Doctrine, and giving another stack the same protection
meant writing guards without command of that stack. Phase C changed the cost: the contract and
the conformance suite test any backend image from outside, the image gate runs on every deploy for
any backend, the checks say out loud what is outside the net, a control backend in Python keeps
the custom path alive in CI. Most of the net no longer depends on the stack. What is left per
stack is its own part: its dependencies, its runtime, its migrations and tests, and the automation
that keeps them current. That part can be built once per stack and run by the same machinery.

## Decisions taken (2026-11-27, the maintainer's)

| # | Decision |
|---|---|
| OS1 | **Three tiers, for every slot:** *default* (the full net, as today), *official* (an Oliva-maintained kind: the contract, its security net — deps, CVEs, Trivy, EOL, lockfile hygiene — and a control in CI, with fewer framework-specific guards, and labelled as such wherever it is chosen), *custom* (phase C). This replaces the roadmap's "an alternative becomes a second default when someone owns its net, not before": an alternative becomes official when its net exists and runs in CI |
| OS2 | **Backends and frontends.** Official kinds are offered for both slots. A frontend is already replaceable today (an independent slot since 1.9.0); offering official ones is expected to be cheaper than backends (no database, migrations or seed). A frontend with its own server (SSR) needs a **frontend contract**, smaller than the backend's and not written yet |
| OS3 | **The order is not decided here.** Which kinds come first is to be analysed against what the community actually needs, in another session. Candidates named so far: FastAPI (Python) and a Node API as backends; frameworks such as Next.js as frontends |
| OS4 | **No queues in an official kind's first version**, and it is on record that queues will be provided for them later. The card's `Uses queues: no` already says it cleanly |
| OS5 | **Scaffolding is designed together with this epic.** A kind is exactly what install-time scaffolding chooses (`--backend=<kind> --frontend=<kind>`); `init --backend=custom` was its first slice. One mechanism, not two |

## What phase C already gives every new kind

The contract and conformance (K1–K10, D1, D2), proven with a non-PHP backend; the image gate before
`down`; the card and its declarations; the slot rule of `sync.sh`; slot-aware `verify`, `doctor` and
CI; `bind_guard`; Trivy over every base image (generic since X22); the EOL check; the control-backend
pattern (`tests/custom-backend/`: a birth, the fixture, `conformance` and `verify`, negative controls).

## What each official kind needs (to be measured in phase 0)

- Its scaffold: the Dockerfile's three targets, the server, real `oliva-migrate` and `oliva-seed`,
  `oliva-test`, the probes, the `HEALTHCHECK`, a card filled out of the box.
- Its ecosystem's net: `deps.sh` report, update and audit (the package audit, the lockfile, the
  equivalent of the constraints-with-a-ceiling guard), `sync.sh locks` for its lockfile, the runtime
  version pinned and checked.
- Ownership: the kind's files travel to the apps that chose it (as the default's do today), and the
  default's do not.
- A control in CI with its negative controls, as `tests/custom-backend/` does.
- Its own `verify` steps where they add something (runtime version, pending migrations).

## Maintenance, stated

The automatable part scales: patch and minor updates, CVE detection, image scans and EOL run the
same machinery per ecosystem, on staggered schedules so they do not land together. Kinds are
independent through their contracts: one can move faster than another without dragging it. What is
not automatic is each framework's major versions, which need someone who understands what they
break; the controls in CI make the breakage loud, the tiers keep the promise honest, and that is
where outside help would count most.

## Phase 0 step 0 (2026-12-05): the generalization risk

The maintainer asked, before any code: design the kind mechanism *genuinely* generic (both
slots, OS2) from the start, but prove it with only one real kind (FastAPI, a backend). This
section is that analysis, written so the session that implements phase 0 does not have to
re-derive it.

### Why n=1 generalization is the actual danger here

Phase C's whole reason to be trusted is that the backend contract and its conformance suite were
proven against a **second real implementation** (the Python control backend in
`tests/custom-backend/`), not designed from reading the PHP backend and reasoning about what
"any backend" should look like. Doing the opposite for the frontend half of the kind mechanism —
designing its shape now, with no frontend kind built yet — is exactly the shortcut phase C's
method exists to avoid. The risk is not "the design might have a bug"; it is "the design is
unverifiable until a frontend kind exists, and by then the cost of being wrong has already been
paid into every place that read the generalized shape as settled" (`slot-paths.txt`, the slot
rule in `sync.sh`, `upgrade-guards.sh`'s `slot:` clause parsing, every `custom_backend()`-style
check in `doctor`/`verify`).

### Concrete ways a backend-shaped mechanism would not transfer to a frontend kind

- **Lifecycle hooks.** The backend contract's hooks (`oliva-migrate`, `oliva-seed`, `oliva-test`)
  assume a database-backed service. An SSR frontend kind has no migrate, no seed, and "test"
  likely means a build-time typecheck/lint rather than a runtime step. If the mechanism models
  hooks as a **fixed, mandatory sequence** every kind must implement, a frontend kind is forced
  into meaningless no-ops. If it models them as a **set of named hooks a kind declares having**,
  a frontend kind simply declares none of the database-shaped ones — cheap to get right now,
  because it does not require knowing anything frontend-specific yet, only that the backend's
  hooks must not be assumed universal.
- **Same-origin assets behind the gateway.** This problem (CSS/JS/images resolving against the
  wrong origin when a reverse proxy sits in front; `basePath`/`assetPrefix`-style framework
  settings) has **no analogue in the backend contract at all** — it is new, and specific to
  serving a UI through a proxy. There is nothing in today's code to generalize from. Designing
  its "generic" shape now would be inventing an answer with no real case to test it against.
- **Signals / graceful shutdown.** The backend's contract clause (SIGTERM drains in-flight work)
  was written against PHP/FrankenPHP's actual behaviour (measured, `docs/oliva/backend-contract.md`
  D-series). Node frameworks, Next.js in particular, have their own known rough edges around
  SIGTERM in standalone/production mode. A frontend contract's signals clause has to be measured
  against a real Next.js (or equivalent) process, not assumed from the backend's.
- **Health semantics.** Lower risk: the backend's `/health` is deliberately DB-free (a liveness
  check); a frontend's is likely to be the same shape (can the process answer at all) or even
  simpler (no dependency to be free of). Probably generalizes cleanly, but still unproven.
- **Card fields that are backend-only.** `Uses queues: no` (OS4) is meaningful for a backend; for
  a frontend kind it is always "no" and carries no information. Harmless, but a sign that the
  card's field set itself may need a per-slot subset, not one shared shape.

### The two-tier split (how to be "truly generic" without guessing)

Not everything here carries the same risk, so it does not all wait for a second kind:

**Safe to generalize now (cheap if wrong, does not depend on a frontend kind existing):**
- The shape of the slot-state value in `.oliva-app`: today `backend=custom` is a literal string
  several places grep for by name (`custom_backend()` in `doctor`, the slot rule, the `slot:`
  clause). Widening it to `backend=<kind>` / `frontend=<kind>` (`custom`, `official:fastapi`,
  `official:nextjs`, …) is a representation change, not a behavioural guess — it can be done once,
  for both slots, informed only by "it must hold an arbitrary kind identifier," which is already
  known to be true without a frontend kind built.
- Modelling lifecycle hooks as **declared and optional**, not a fixed sequence every kind runs —
  this follows directly from the backend/frontend asymmetry already visible above, with no
  speculation needed about what a frontend kind's hooks actually are.
- A card file per kind (`CONTRACT.md`-equivalent), the pattern phase C already proved for the
  backend; its existence and where it lives generalizes safely, its *content* does not (that is
  per-kind, written when the kind is).

**Explicitly deferred — not designed until a real frontend kind forces it:**
- Same-origin assets / gateway interaction for SSR.
- The frontend's signals clause.
- Whatever else a real frontend kind's phase 0 measurement turns up that the backend's did not
  anticipate (the backend-slot epic's own history — M1–M8, QC1–QC9 — is exactly this: each phase's
  "measured, not assumed" findings routinely contradicted what the roadmap had guessed beforehand).

This mirrors how phase C treated the custom backend: build what is proven cheap and
representation-only up front, measure the rest against a real second implementation before
calling it generic.

### Decisions for phase 0 (the maintainer's, 2026-12-05)

| # | Decision |
|---|---|
| OS6 | **Order resolved:** FastAPI first, as a backend kind. Not from a community signal — Oliva has no external users to read one from yet — but from the maintainer's own judgement of what is worth building and proving the mechanism with. OS3's "analysed against what the community needs" is superseded for this round; revisit if Oliva ever has outside users to read a real signal from. |
| OS7 | **The kind mechanism is built on the two-tier split above:** the state format, the optional-hooks model and the card-file pattern are generalized now, for both slots, informed by the backend/frontend asymmetry already visible without a frontend kind; same-origin assets, the frontend's signals clause and anything else frontend-specific are explicitly left to the first real frontend kind's own phase 0, not guessed at here. |

## Scope and decisions for the scaffolding (the maintainer's, 2026-12-05)

**Scope.** Scaffolding offers, at birth, what Oliva offers today: several services, each replaceable
and each able to be absent; the app chooses which to integrate. Absent is designed with the state
model from the first line, not after it: a model built without it would be reworked everywhere it is
read (the marker's readers, the sync's slot rule, the compose assembly, every guard).

| # | Decision |
|---|---|
| OS8 | **Kinds travel materialized.** Sources in `scripts/oliva/kinds/<slot>/<kind>/` with a manifest classing each file (`owned`, `shared`, `app`, `lock`); birth copies them into the slot; every sync applies the kind's difference between the app's previous version and the new one, by class, with 3-way merges (`git merge-file`) whose conflicts are seeded in git's index (measured: `UU`, commit refused, rerere records them). Why: deterministic (the manifest says what moved; no rename guessing, #57), grows as N+M, reviewed as code on `main`. Discarded: a `release` branch per combination (N×M untested branches) and an overlay branch per kind (git's rename detection) |
| OS9 | **The sync hands off to the destination's engine** (`sync.sh start` only), released alone as 1.14.2: #55 made every change to the sync's own logic arrive one hop late, and cost 1.13.2 and phase D's manual `init --adopt` step |
| OS10 | **Four states per slot** (`default`, an official kind by name, `custom`, `absent`), designed together. **The gateway is not absentable**: it is the only published port and what makes one origin |
| OS11 | **Build order:** the state model, then absent for every slot, then kinds (FastAPI). Release split decided by size, never by cutting the design |
| OS20 | **Release split** (2026-12-10, end of phase B): 1.15.0 = the state model, absent slots, `./oliva slot`, CI/docs, and the fixes of X48/X49; the kind mechanism goes to 1.16.0. Details: the runbook's OS20 |
| OS19 | **Official kinds leave the epic: an open track that never closes** (2026-12-10). The epic ships the kind mechanism, proven with fidelity by an executable test kind (the control backend as its files: conformance and `verify` green at birth and after each sync). FastAPI (OS6, OS14, OS16, OM12) is the first candidate of the track, taken on when it is sustainable and a community stands behind it; so is every later kind, one at a time, each with its own phase 0. Details: the runbook's OS19 |

Findings H1–H6, the combination rules C1–C10, measurements OM1–OM6 (Compose `include` and
`depends_on` semantics on 2.26.0, `git merge-file` and seeded conflicts) and the questions Q1–Q6
are in the runbook. Q1–Q6 were answered on 2026-12-09 and are the runbook's OS12–OS17: the scheduler is a
slot (default/absent); shared infra is not a birth flag (the data-moving gap is T10, owed to the
`oliva-shared-infra` kit); FastAPI v1 has no joint; `./oliva slot` is in scope, restricted, written for the
user; FastAPI's docs under `/api/docs` with Swagger UI's assets from the image, off in prod, the CSP
untouched; 1.15.0 bumps `compose_layout` through the hand-off (plus N14: an app jumping past 1.14.2).

## Open questions (next session)

1. ~~The order of the kinds (OS3), from what the community needs.~~ **Resolved (OS6):** FastAPI
   first, by the maintainer's own need.
2. The mechanism of kinds, as the core of scaffolding: how a kind declares its files, its owned
   paths, its checks and its net; how `slot-paths.txt` and the slot rule generalise from
   `backend=custom` to `backend=<kind>` and `frontend=<kind>`. **Narrowed (OS7):** the state
   format, the optional-hooks model and the card-file pattern are the part to build in phase 0;
   measure the rest against FastAPI before generalizing further.
3. The frontend contract: port, `/health` or equivalent, signals, logs, same-origin assets, what the
   gateway needs from an SSR frontend. **Deferred (OS7):** explicitly out of scope until a real
   frontend kind exists to measure it against — see "Phase 0 step 0" above for why guessing its
   shape now (same-origin assets especially) is the risk, not the shortcut.
4. What exactly the *official* tier promises, written so it can be checked.
5. Testing combinations: each kind against its contract (one control per kind), not every pairing.
6. Per ecosystem: which tools are stable enough to build the net on.
7. Queues for official kinds (OS4): when, and with which consumers.

## Scaffolding measurements (step 0, 2026-12-09)

OM7–OM10 and OM13 were measured and the plan re-analysed point by point (R1–R22): results, probes and the
rewritten phases live in the runbook, [`E-official-services-runbook.md`](E-official-services-runbook.md)
("Step 0" and "Re-analysis after step 0"). What changed the design: the state file moves to the root
(`compose.state.yml`), the gateway learns presence and externality from two variables (staging), `.env.backend`
and the scheduler's crontab join the slot lists, and the combination rules are code over per-state
capabilities in data (OS9 made the rule file unnecessary).
