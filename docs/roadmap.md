# Roadmap

Direction, not a release schedule. Oliva is built by one developer (plus an
agent), so this is a statement of *where it's heading and why* — not a backlog
with dates. Items move when the work that justifies them appears, not before.

Honest scope up front: Oliva solves **its own problem well** — running a handful
of decoupled apps on shared infrastructure, maintained by one person. It is not
trying to be the next general-purpose framework, and nothing here assumes a
community or a market. If it ever becomes more than that, it'll be by accident,
on top of decisions that were already sound.

---

## Guiding principle: assumed → chosen, all the way down

The through-line of every item below is the same move Oliva has been making
since day one: **turn what is assumed into what is chosen.** Taken to its end,
that move has three steps:

1. **Some services optional, some infra external.** `queues`, `cron` and the
   realtime hub hang behind Compose profiles; shared-infra swaps the local
   Postgres/RabbitMQ for shared ones on the same host.
2. **No mandatory services.** *(Since 1.15.0.)* An app composes only the pieces
   it needs, and nothing it didn't ask for is present to turn off: it is born
   without a slot (`./oliva init --<slot>=absent`) and moves the opt-in ones
   later (`./oliva slot`).
3. **Every piece optional *and* replaceable.** Any role can be filled by
   something other than Oliva's implementation. Oliva keeps offering, and
   encouraging, the one it has made robust.

Steps 2 and 3 are the same idea. "Optional" means *replaced by nothing*;
shared-infra was already *replaced by something external*. So every role in an
Oliva app is a **slot**, and every slot is in one of three states:

| State | What it means | Who answers for it |
|---|---|---|
| **Default** | Oliva's own implementation | Oliva, with its full safety net |
| **Replaced** | Something else that honors the slot's contract | Whoever replaced it, and Oliva says so out loud |
| **Absent** | The app doesn't need the role | Nobody, at zero cost |

The destination is closer to opt-in services than to a monolith with switches.
It is still not a neutral menu, though: the default is the path Oliva stands
behind (item 2).

---

## Guiding principle: no silent failures — catch, don't scorn

Oliva is meant to be safe for whoever is at the keyboard, including people who
build by prompting an agent and don't yet have the mental model to suspect what
*doesn't* fail. Most of the industry answers that with contempt. Oliva's stance is
the opposite: the inattention is real and inevitable, and catching it serves
better than attacking it. Vibe coders are included here on purpose.

What that means in practice is a design rule, not a feature list:

- **A failure that makes no noise is a bug in Oliva**, not in whoever triggered
  it. A scheduler that never starts, a container that outlives its deploy, a
  dependency that silently jumps a major or silently stays behind: none of these
  raised an error before 1.4.2, and every one of them is now loud.
- **The warning has to reach the agent.** In practice the "vibe coder" at the
  keyboard *is* an agent reading `AGENTS.md` and script output. That is the
  reader that never scrolls past a line, so guards live where the agent acts:
  in the scripts it runs and in CI, with a message that names the fix.
- **Loud locally, blocking in CI where possible.** A warning protects only
  someone who reads it. A red CI protects everyone.
- **Zero cost when it doesn't apply.** Oliva still has to serve a simple app. A
  guard for a feature the app doesn't use (an empty crontab, no PHP extensions)
  must do nothing at all.

This doesn't replace care: the serious failures still get caught by someone
reading every line and asking for a hard recheck at the sensitive points. It is
the net underneath, for the times nobody is looking.

---

## 1. Friction-driven optimization

Stop guessing at weak points; find them by use. The method: **bootstrap a fresh
fork and record every friction** — each manual step, each `UPGRADING.md` note
applied by hand, each "just this once" edit to an `owned-path`, each service
brought up but never used. That log *is* the optimization backlog, prioritized
by real pain instead of intuition.

Axes to watch while doing it:

- **Temporal** — steps that take longer than they should; anything repeated on
  every fork.
- **Spatial** — services/images/code shipped and never used by a given fork.
- **Security** — not by eye: `scripts/oliva/deps.sh audit` (composer + yarn
  audit + Trivy) as the baseline; `/security-review` for what audit can't cover
  (authz, port exposure, JWT/secret handling).

> **Decision note — Snyk: no por ahora (low priority).** Evaluado 2026-10-24.
> El stack OSS actual (`composer audit` + `yarn audit` + Trivy sobre imágenes
> base + la capa php.net para el runtime) cubre deps + SO + runtime para la
> escala de hoy, así que Snyk no entra todavía. Dos razones de fondo:
> (1) el gap que motivó mirar — el runtime de PHP — es por el build estático de
> FrankenPHP, que Snyk Container probablemente *tampoco* detecte, así que no
> reemplaza la capa php.net; (2) Snyk es SaaS (manifests a su nube + token en
> CI), fricción nueva contraria al norte autocontenido de Oliva, y su free tier
> limita tests/mes.
> **Dónde rendiría SAST (código, no deps):** en los **forks**, que es donde vive
> la lógica de dominio escrita a mano — Oliva se queda flaco por diseño, así que
> auditar su propio código rinde poco. SCA (CVEs de deps) aplica a ambos pero ya
> está cubierto.
> **Cuándo reconsiderar:** (a) querer SAST real sobre los forks, o (b) tantos
> forks que un dashboard gestionado cross-repo ahorre tiempo. Antes que Snyk,
> mirar **Dependabot** (gratis, sin SaaS de terceros; alerting temprano de deps).
> **Cómo integrarlo si llega el día:** a Oliva (scripts/CI + `owned-paths.txt`),
> para que baje por `sync.sh` a cada fork — igual que `deps.sh audit`; lo único
> per-repo es la cuenta/token en el CI de cada uno.

The output feeds everything below — especially the scaffolding work, which
should not be designed until this signal exists.

The log exists since 2026-11-14: [`friction-log.md`](friction-log.md), with a first
clean-room run, a security pass, the table of what varies between apps and a
ranked triage ([`epics/E-friction-log.md`](roadmap/epics/E-friction-log.md)). It
stays open: every later friction is a row there.

## 2. Composable services: every role optional and replaceable

The destination from the first guiding principle, made concrete.

### Three tiers per role: default, official, custom

Until 1.13.0 this section said: Oliva makes **one** implementation of each role robust, and an
alternative becomes a second default when someone owns its net, not before. The reason was sound:
the net (`deps.sh`, `sync.sh locks`, the unbound-constraints guard, `verify`'s PHP steps, the CI
jobs) assumed composer, PHP and Doctrine, and a guard written without real command of the stack it
guards is worse than none, because it suggests a protection that isn't there.

Phase C of the backend slot changed what the net is made of. The contract and the conformance suite
test any backend image from outside; the image gate runs before every deploy's `down` for any
backend; the checks name what is outside the net; a control backend in another language keeps the
replaced path alive in CI. Most of the net no longer depends on the stack. So every role now has
**three tiers** (decided 2026-11-27, [`epics/E-official-services.md`](roadmap/epics/E-official-services.md)):

- **Default:** the implementation Oliva stands behind with its whole net, as before.
- **Official:** an Oliva-maintained alternative (a FastAPI backend, say). It ships with the slot's
  contract, its own security net (dependencies, CVEs, base images, end of life, lockfile hygiene,
  automated like the default's) and a control in CI, with fewer framework-specific guards, and it is
  labelled as such wherever it is chosen. **An alternative becomes official when its net exists and
  runs in CI.** Not before.
- **Custom:** anything that honours the slot's contract (`./oliva init --backend=custom`). Oliva
  guarantees the contract and everything *around* it: routing, infra, deploy, the image tested from
  outside. What happens *inside* (deps, tests, schema, seeding safety) belongs to whoever chose it.

**Encouraged structurally, not rhetorically.** The default asks for nothing: no flag, no config.
Anything else has to be declared. The easy path is always the robust one, and leaving it is a
deliberate act.

**Replaced must be loud. Absent must be silent.** A replaced slot can't look covered: `doctor`,
`verify` and CI say which slot is outside the net and which checks don't run for it. That is the
no-silent-failures principle applied to Oliva's own limits. An absent slot costs nothing and prints
nothing.

**The door for contributors.** Someone who knows another stack well can contribute an official kind
and help keep its net alive; that is where outside help counts most (a framework's major versions
are the part no automation understands).

**Official kinds: an open track** (decided 2026-12-10, OS19 of the scaffolding epic). Taking on kinds is
not an epic with an end: Oliva stays open to supporting more of them for as long as it lasts, one at a
time, each when it is sustainable to keep its net alive and a community stands behind it. The scaffolding
epic designs the mechanism (a kind's files materialized at birth and merged on every sync), to be proven
with an executable test kind; it ships no official kind. The mechanism ships in 1.16.0, after 1.15.0's
absent slots (OS20). FastAPI is the first candidate, with its design already
written (the scaffolding runbook, "Phases D and E — carried out of the epic"). Each kind starts with its
own phase 0: what its net needs, measured, before a line of it is written.

### The slots

| Role | Default | Contract | Kind | Today |
|---|---|---|---|---|
| Edge / gateway | Caddy, its own `gateway` service | routes `/api`, `/health` and realtime to their slots; security headers, CSP; `/gateway-health`; trusted_proxies | independent | own container since 1.9.0; `GATEWAY_*_UPSTREAM` replace a slot behind it since 1.13.0 (staging: `STAGING_GATEWAY_*`), in production only with something outside the stack: an app's own service inside the production stack is friction X27 |
| Frontend | Vite build, served by Caddy | static assets behind the gateway, same-origin API | independent | plain upstream of the gateway (no routing, no CSP) since 1.9.0 |
| Backend / API | Symfony on FrankenPHP | HTTP `:80`, `/api`, a real `GET /health`, `migrate` and `seed` hooks | anchor | the realtime hub left in 1.10.0; since 1.11.0 migrations are a one-shot `migrate` service and `/health` is the healthcheck. since 1.12.0 the contract is [`docs/oliva/backend-contract.md`](oliva/backend-contract.md), tested from outside by `./oliva conformance` (CI). Replacement: [`epics/E-backend-slot.md`](roadmap/epics/E-backend-slot.md) |
| Realtime | Mercure hub | HTTP publish with a JWT, SSE subscribe | independent | own `realtime` service (profile `realtime`) since 1.10.0; backend publishes through the bus + `realtime-relay` |
| Database | Postgres + pgvector | `DATABASE_URL`, Postgres ≥ 15 with `vector` | backend-tied | always on locally; external via shared-infra |
| Queue | RabbitMQ (`queues`) | AMQP DSN | backend-tied | optional; external via shared-infra |
| Worker | Messenger consumer | an image and a long-running command | backend-tied | optional (`queues`), every environment since 1.8.0; a declared external consumer is announced |
| Scheduler | supercronic (`cron`) | runs commands on a schedule | backend-tied | optional; built from the backend image |

**Two kinds of replacement.** An *independent* slot can be swapped and no other
slot notices, as long as the contract holds over HTTP or SSE. A *backend-tied*
slot is spoken to by the backend's own code (Doctrine, Messenger), so its
contract is written in terms of what the default backend speaks. A managed
Postgres is a clean swap; shared-infra already does it. MySQL, or Redis instead
of RabbitMQ, also means changing the backend, and that is part of the cost the
replacer takes on.

### Shared-infra: the first replacement, already shipped

The shared-infra layer (`~/infra`: shared Postgres + RabbitMQ + reverse proxy
for several Oliva apps on one host) is this item already working. It replaces
two backend-tied slots with external ones that honor the same contract. Its
long-term shape is **not** a standalone project, nor a separately maintained
module (which would need manual sync). It's an install flag, `--shared-infra`
(item 3).

### First: unbundle the roles

A role that lives inside another container can't be replaced on its own, and
today three containers carry more than one role. Planned in
[`epics/E-unbundle-roles.md`](roadmap/epics/E-unbundle-roles.md): the gateway in
1.9.0, the realtime hub in 1.10.0, the rest as written contracts.

- **`frontend` is also the gateway.** Replacing the frontend (say, with Next.js)
  silently drops the routing to the backend and the security headers.
- **`backend` is also the realtime hub** (a `mercure` directive in
  `backend/frankenphp/Caddyfile`), and it runs the DB lifecycle (wait-for-db,
  migrations on boot, JWT key generation) from a PHP entrypoint.
  Replacing the backend silently drops realtime. Extracting the hub (`realtime`
  profile) reverses the decision recorded in
  `oliva-upgrade-optional-services.md`. Publishing then becomes an HTTP POST
  with a JWT, which works from any stack.
- **`scheduler` and `worker`** build from `./backend` and assume `bin/console`
  and Messenger.

Separating these is a precondition, and it's worth doing even for forks that
never replace anything: each piece becomes individually optional too.

### The backend: the hardest slot

In progress: [`epics/E-backend-slot.md`](roadmap/epics/E-backend-slot.md). Phase A (the
default honouring its own contract) shipped in 1.11.0; phase B (the contract written,
[`docs/oliva/backend-contract.md`](oliva/backend-contract.md), and the conformance suite that
tests any backend image against it) in 1.12.0. Phase C (1.13.0) makes a replaced backend declared: `./oliva init --backend=custom`, the contract card, the slot rule of `sync.sh`, the image gate on every deploy, slot-aware checks, probes for the declared clauses and a control backend in CI. Phase D (1.14.0) gives the app a compose layer of its own: Oliva's compose files under new names, one helper that builds every stack's file list, `compose.app.yml` (the app's services, every stack) and `compose.override.yml` (dev only) with rules checked before every `down`, staging's own secrets, and `init --adopt` carrying each app across (frictions X27, X31, X34, X36 fixed; X35 checked, its lasting fix waits on the shared-infra kit). Beyond the unbundling, these coupling points are implicit today and the
contract has to make them explicit:

- **Network:** HTTP on `:80` (no TLS), and a real health check (until 1.11.0 the
  image checked Caddy's admin port, not the app). It has to respect `X-Forwarded-For` from the
  gateway's trusted proxy, because login throttling depends on it.
- **`DATABASE_URL`** without Doctrine-only params (`serverVersion=…`, as printed
  by `provision-postgres.sh`).
- **Staging seeding:** `deploy-staging.sh` calls `doctrine:fixtures:load`, and
  the "can't seed prod" guard is structural (`--no-dev` removes the command). A
  replacement needs a `seed` hook *and* an equally structural guard.
- **Sync:** `owned-paths.txt` owns `backend/Dockerfile` and `backend/frankenphp/`.
  A fork with another backend would keep receiving FrankenPHP changes it can't
  use, so `sync.sh` has to know which slots a fork replaced.

### Why it waits on item 3

Compose profiles can only toggle *services*, not *code*. A fork with no queues
still ships the `rabbitmq` block, the `worker` and the example migrations. A
fork with its own backend still ships, and syncs, FrankenPHP. Absent and
replaced slots only become clean when a fork is *born* with what it chose
(`--queues`, `--backend=<kind>`, `--shared-infra`), so there's no default code
left to sync or guards to skip.

The first contracts are written, and executable: since 1.6.0 every variable
belongs to a slot in `scripts/oliva/env.manifest`, and `./oliva env check` reports
each slot as default, replaced or absent from what Compose resolves
([`epics/E-config-contract.md`](roadmap/epics/E-config-contract.md)). Replacement
is inferred there, not yet declared.

What can start earlier, as item-1 work: writing the remaining contracts down, and
probing them. Bootstrap a throwaway fork that replaces a slot (a minimal non-PHP
backend, a different frontend) and log every place that breaks, or worse,
doesn't.

## 3. Install-time scaffolding (the "flags" system)

The lever that makes item 2 possible. The distinction is categorical:

- **Profiles = runtime.** All code ships to every fork and is switched off with a
  flag. There is always something present to turn off.
- **Scaffolding = install-time.** The fork is *born* with only what it asked for.
  Nothing to turn off because it was never there.

Every slot state from item 2 becomes a choice made here: default by omission,
absent or replaced by flag. **Shared infra is not one of them** (OS13 of the
scaffolding epic): it is a property of the host (its `.env`, the script it
runs, the `shared` level of the compose files), not of the app's birth, and
an external database or broker is not a slot state.

> **Its first slice shipped in 1.7.0**, and only that slice: `./oliva init` gives a
> new app its identity (name, its own README, `AGENTS.md`, log and glossary, no
> demo), born from a `release` branch that carries the framework without Oliva's
> own files ([`epics/E-app-birth.md`](roadmap/epics/E-app-birth.md)). The friction
> log asked for exactly this first: identity is what every app changes.
>
> **Absent slots shipped in 1.15.0** (the scaffolding epic,
> [`epics/E-official-services.md`](roadmap/epics/E-official-services.md)): every slot but the gateway takes
> `--<slot>=absent` at birth (a combination Oliva cannot run is refused before anything is written), every
> check and every sync follows the app's states, and `./oliva slot` moves queue, realtime, scheduler and
> frontend between default and absent after birth. `--backend=custom` (1.13.0) was the first replacement.
> **Kinds** (`--backend=<kind>`, Oliva's files for another implementation of a slot) come with 1.16.0.

## 4. Agent layer: one entry point, vendor-neutral spec

Two changes to how Oliva presents itself to whoever operates it — human or agent.

**An executable CLI (`./oliva`).** Today the interface *is* script paths:
`scripts/oliva/deps.sh due`, `scripts/deploy.sh`. The cost isn't typing, it's
structural. The agent doc is a SHARED file, so every doc reference to a path
means that moving, splitting or renaming a script becomes a diff in a file every
fork also edits — conflict surface in all of them. A stable `oliva <verb>` is an
indirection layer: the internals can move without touching a line of the shared
docs. Same reasoning that already justifies `owned-paths.txt`.

**`AGENTS.md` instead of `CLAUDE.md`.** The content is vendor-agnostic —
runbooks, conventions, protocols — and only the filename names a vendor.
`AGENTS.md` is the open format for exactly this, stewarded by the Agentic AI
Foundation, and read natively by Codex, Cursor, Gemini CLI, Copilot, Aider, Zed
and others, Claude Code included. Whoever forks Oliva should be able to bring
their own tool without renaming anything.

**Not blocked on item 1.** Unlike items 2–3, this needs no friction signal: it
changes the entry point and the naming, not what Oliva ships. It is also the
socket item 3 plugs into — an installer is `oliva new --queues --shared-infra`,
which needs the dispatcher to exist first.

**Deliberately out of scope:** flags on `oliva deploy`. Those *are* item 3, and
they wait on item 1 like everything else. The operational commands ship as thin
pass-throughs with no new flags.

Plan and decisions: [`docs/roadmap/epics/E-capa-agentica.md`](roadmap/epics/E-capa-agentica.md)
(shipped in v1.4.0).

---

## 5. One language, no personal names

Two cleanups of the same kind as item 4: Oliva's surface shouldn't encode *who*
maintains it or *which language* they happen to speak. Item 4 removed the vendor
from the filename; this removes the maintainer from the content.

**English everywhere.** Today the split is accidental, not designed: `README.md`,
this roadmap and `docs/sanity-checks.md` are English, while the docs a fork
actually reads under pressure are Spanish — `AGENTS.md`, `docs/oliva/UPGRADING.md`,
`docs/oliva/actualizaciones.md`, `docs/concepts.md`, `docs/qa-y-staging.md`,
`agent-commands.md`, `agent-commits.md` and the files under `docs/roadmap/`. The
worst offender is `UPGRADING.md`: it is the single most fork-facing file in the
repo — the one `sync.sh` prints to whoever is mid-merge — and it is the one a
non-Spanish-speaking fork can least afford not to read. Same argument as item 4:
whoever forks Oliva should be able to operate it without inheriting the
maintainer's defaults.

**No personal names.** The maintainer's first name appears in 6 tracked files
(most of them in `agent-commits.md`, plus the agent docs and the epic). Agent
docs should address a role, not a person: "the user" / "the maintainer". The
copyright holder in `LICENCE` is the one legitimate exception.

**Not blocked on anything.** Like item 4, this changes how Oliva presents itself,
not what it ships. It can start any time and land incrementally, doc by doc.

**Two decisions to make before starting:**

- **`UPGRADING.md`: translate retroactively or forward-only?** Its section format
  is parsed by `sync.sh`, and forks already synced read those sections as
  history. Rewriting past sections edits a record forks were shown in Spanish;
  switching only from the next version on leaves the file bilingual. Forward-only
  is the cheaper bet, with a one-line note at the top.
- **`agent-commits.md`**: it is a log, not a document. Likely freeze the existing
  entries and write new ones in English, rather than retranslate 22 entries.

Once this lands, the honest-scope note in `README.md` ("Some operational docs are
in Spanish, the maintainer's language") comes out.

---

## Sequencing

The items are dependency-ordered, not priority-ordered:

```
1. Friction log  ──►  3. Scaffolding/flags  ──►  2. Composable services
   (produces the        (the mechanism)           (the goal: every slot
    signal)                ▲                       default, replaced or absent)
                           │
4. Agent layer  ───────────┘
   (CLI + AGENTS.md)
```

Item 1 is cheap and can start any time, and so can item 2's groundwork:
unbundling roles, writing the contracts, probing them with a throwaway fork.
Item 2's clean form waits on item 3, which waits on item 1's signal. Item 4 is
already shipped: it built the entry point that item 3 later extends.
Item 5 sits outside the chain entirely — it is presentation, not mechanism, and
can land doc by doc whenever a file is being touched for another reason.
