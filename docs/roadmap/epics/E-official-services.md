# Epic — Official services: more than one supported kind per slot

> **Status:** draft (2026-11-27). The direction and the first decisions are taken; nothing is
> planned or built. Next session: the open questions below, then a phase 0 of research and
> measurement, in the method of the backend-slot epic. · **Origin:** the backend-slot epic's
> phase C, which made every slot declared and tested from outside, and the maintainer's question
> that followed: now that nothing depends on anything, can Oliva offer more than one robust
> backend and frontend?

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

## Open questions (next session)

1. The order of the kinds (OS3), from what the community needs.
2. The mechanism of kinds, as the core of scaffolding: how a kind declares its files, its owned
   paths, its checks and its net; how `slot-paths.txt` and the slot rule generalise from
   `backend=custom` to `backend=<kind>` and `frontend=<kind>`.
3. The frontend contract: port, `/health` or equivalent, signals, logs, same-origin assets, what the
   gateway needs from an SSR frontend.
4. What exactly the *official* tier promises, written so it can be checked.
5. Testing combinations: each kind against its contract (one control per kind), not every pairing.
6. Per ecosystem: which tools are stable enough to build the net on.
7. Queues for official kinds (OS4): when, and with which consumers.
