# UPGRADING — notas para forks

Una sección por versión de Oliva, la más nueva arriba. `scripts/oliva/sync.sh` muestra
al fork las secciones más nuevas que su `OLIVA_VERSION`. Formato fijo (lo parsea el script):
encabezado `## X.Y.Z — fecha`, después **Acción requerida en el fork** (pasos concretos,
o "ninguna") y **Qué cambió** (resumen; el detalle está en `git log`).

**Etiquetas de acción (desde 1.5.0, `release.sh` las exige).** Cada ítem de "Acción requerida"
es un bullet `- [lugar] ...` o `- [lugar, guard: <id>] ...`:

| Lugar | Dónde se hace | Quién lo vuelve a mostrar |
|---|---|---|
| `merge` | durante el sync, en el repo | `sync.sh start` (antes de resolver) |
| `local` | en el checkout de desarrollo, fuera de git (`.env`, archivos gitignored) | `./oliva doctor` hasta `./oliva ack` |
| `host` | en cada host donde se deploya (`.env` del VPS) | `deploy*.sh` en ese host hasta un `ack` ahí (y `doctor` como recordatorio) |
| `decisión` | lo elige el fork | `./oliva doctor` hasta `./oliva ack` |

`guard: <id>` = un chequeo de `scripts/lib/upgrade-guards.sh` (o un step de `verify.sh`) que
verifica el estado real. Un ítem con guard no se lista como pendiente: el guard avisa en
`verify`/`deploy` mientras el estado esté mal, y no se puede callar con `ack`.

Al escribir una acción, en este orden: **eliminarla** (que el cambio no le pida nada al fork)
**> guard > etiqueta sin guard** (se muestra hasta el ack) **> texto suelto**. Casi todo lo que
parece "manual" es estado que vive donde git no llega (un `.env`, otro host); eso se chequea.

> **From 1.6.0 on, sections are written in English** (roadmap item 5). The headings the
> scripts parse have an English form, **Action required in the app** and **What changed**, and
> the place `decision` equals `decisión`. Earlier sections stay as they were written.

## 1.15.0

> **Oliva's compose files are split by slot and level, and each app's list comes from its `.oliva-app`.**
> `compose.prod.yml`, `compose.staging.yml` and `compose.shared-infra.yml` are gone: each slot has
> `compose/<slot>/{base,dev,prod,shared,staging}.yml`, what two slots need from each other lives in
> `compose/joints/<a>+<b>/`, and `compose.base.yml` keeps the gateway and the networks. `compose.yaml`
> includes `compose.state.yml`, this app's list, rendered from `.oliva-app`. Every stack resolves exactly
> what it resolved on 1.14.2. A bare `docker compose` still works.

**Action required in the app**

- [merge, guard: compose-layout] Sync to 1.14.2 first if you are on 1.14.0 or 1.14.1
  (`scripts/oliva/sync.sh start v1.14.2`), then to 1.15.0: the 1.15.0 engine then renders
  `compose.state.yml`, records `compose_layout=1.15.0` in `.oliva-app` and commits it after the merge
  (`sync: the 1.15.0 compose layout…`); nothing else to do. An app that jumped straight from 1.14.0 or
  1.14.1 is merged by its old engine, which does neither: `verify` (step `compose-layout`), `doctor` and
  both deploys say so and stop; run `./oliva init --adopt` on the sync branch, before `sync.sh verify`.
  It renders the state file and records the layout; nothing of yours moves.
- [decision] A script or a document of your own that names `compose.prod.yml`, `compose.staging.yml` or
  `compose.shared-infra.yml` stops working (Compose: "no such file"). Use `$(./oliva compose-files
  <dev|prod|shared|staging>)` instead: the list, in its order, for this app's slots.

**What changed**

- The compose layout (scaffolding B1). `scripts/lib/compose-files.sh` builds every stack's list from the
  marker: per level, the gateway's file, then each present slot's, then the joints whose two slots are
  present, `compose.app.yml` last. `./oliva compose-files` keeps its interface.
- `compose.state.yml` is rendered by birth, `init --adopt` and the sync; it is never edited by hand. The
  `compose-layout` guard is red while it differs from what `.oliva-app` says, and while a file of a slot the
  app left out is still there (none can be left out yet: that comes with the next steps of 1.15.0), and while a
  `.yml` under `compose/` is one no stack loads (not Oliva's, nor a custom backend's `dev.<slot>.yml` for slots
  that exist): before, such a file was ignored with nothing said.
- **`backend=custom`:** only the backend's dev files are the app's now (`compose/backend/dev.yml`,
  `dev.queue.yml`, `dev.scheduler.yml`, `dev.scheduler+database.yml`). `compose/backend/{base,prod,shared,staging}.yml`
  are Oliva's (the contract every backend runs under) and arrive with the sync. An app born custom on 1.15.0
  gets its dev setup in three files (backend services; the worker; the scheduler); an older custom app keeps
  its one `compose/backend/dev.yml`, which still works.

## 1.14.2 — 2026-12-09

> **The sync hands off to the destination's engine** (scaffolding epic, OS9), released alone so that
> every later hop, 1.15.0 included, is run by the code of the version it goes to.

**Action required in the app**

None. Nothing here asks anything of an app. If you are on 1.14.0 or 1.14.1, sync to 1.14.2 before a
later version: `scripts/oliva/sync.sh start v1.14.2` if `release` has moved on. That one hop is still
run by your current engine; every hop after it hands off.

**What changed**

- **sync.sh (OS9):** `sync.sh start` now extracts the destination's `scripts/oliva/` and `scripts/lib/`
  into a temporary directory and runs that engine, reading Oliva's data files from it (not from your
  tree, still the previous version until the merge). It says so: `handing off to the sync engine of
  Oliva X`. A destination older than 1.14.2 is merged by your engine, out loud; an engine protocol your
  sync does not know stops before anything changes, naming the version to sync to first. `check` (and
  so `doctor`) never runs a ref's code. A ref that is not on `oliva-upstream/release` is announced.
- **deps.sh with `backend=custom`:** the composer, PHP runtime, FrankenPHP and PHP/Symfony EOL layers
  say `SKIP (backend=custom: outside Oliva's net)` instead of running on nothing (`report` died
  silently, `audit` reported "runtime (PHP): ok" for a layer that never ran, `update` died). `update`
  commits only the files that exist.
- **env.manifest value rules:** a `gen:` rule that is not `gen:hexN` with N of at least 16 bytes, or a
  `same:` that names no variable, is now an error naming the line, in `env init`, `env check`, `verify`,
  `doctor` and both deploys. Before, `env init` wrote such a secret **empty**, reported it "generated" and
  exited 0. None of the known apps declares a `gen:` rule.
- **deps.sh audit:** the runtime row says "not checked, see above" when the PHP check could not verify
  (it said "ok"); the summary no longer stops silently when yarn's output has no findings line; the
  tools image's base is the stage named `frankenphp_upstream` exactly, and a failed build of it stops.

## 1.14.1 — 2026-12-05

> **Patch from the real crossing of three apps to 1.14.0** (friction log run 4/5, X39–X45).
> Fixes Oliva's own sync tooling; nothing here changes how a stack runs.

**Action required in the app**

- [decision] If you declared a DSN-shaped secret (`MAILER_DSN`, `TELEGRAM_DSN`, or similar)
  `plain` to work around a placeholder breaking a production build (X40): `env check` now
  accepts Symfony's no-op transport, `null://…`, as a neutral value in a tracked file. You can
  re-declare it `secret` in `env.manifest`, which puts it back under every secret protection
  (the tracked-file scan, the by-value leak search, staging's own secrets).

**What changed**

- **X39 (sync.sh):** `fetch_upstream` decided whether `release` exists upstream by whether the
  fetch itself succeeded — a stale local ref (from a deleted branch or a non-standard refspec
  used before) makes the fetch fail with "cannot lock ref" even when the branch exists and the
  network is fine, and the old code read that as "no release branch" or "offline" and silently
  fell back, in the worst case merging Oliva's own `main` (with its project files) into the app.
  Existence is now decided with `git ls-remote`; a failed fetch while the branch is confirmed to
  exist stops with git's real error and the fix (`git remote prune <remote>`), never inferred as
  "no such branch."
- **X40 (env-check.sh):** a secret shaped as a DSN had no value that satisfied both the
  tracked-file check and a production build that parses it at cache-warm time. `null://…` is now
  accepted as a neutral value in tracked files for such a secret, documented in the guide's
  environment contract.
- **X41 (test.sh):** `backend/frankenphp/test.sh` no longer hides the test database's
  create/migrate errors behind `--quiet`; a failure now shows its real cause instead of a bare,
  unexplained FAIL.
- **X43 (sync.sh):** `sync.sh start` checks the tree is writable before the merge begins
  (root-owned files from before 1.8.0 used to abort `git merge` halfway, leaving untracked files
  with no `MERGE_HEAD`) and prints the `chown` fix.
- **X45 (UPGRADING.md, doctor):** 1.7.0's note on removing the live demo now says to also remove
  `backend/src/Controller/LiveController.php`; `doctor` has a cheap check for the orphan case (the
  controller present without `frontend/src/js/live.js`).

## 1.14.0 — 2026-12-05

> **Compose files have new names, and the app's own compose edits have files of their own.**
> `docker-compose.yml` is `compose.base.yml`, the overlays are `compose.prod.yml`,
> `compose.staging.yml` and `compose.shared-infra.yml`, and Oliva's dev setup is `compose.yaml` plus
> one `compose/<slot>/dev.yml` per slot. Everything the app adds lives in `compose.app.yml` (every
> stack) or `compose.override.yml` (dev only), which Oliva never writes. A bare `docker compose`
> still works.

**Action required in the app**

- [merge, guard: compose-layout] Once the merge is committed, on the sync branch, before
  `scripts/oliva/sync.sh verify`: `./oliva init --adopt`. It reads the edits this app had in
  `docker-compose.override.yml` from git history, writes them to `compose.override.yml`, removes the
  old files, and proves the result: every stack resolves what this app had before, nothing more.
  What it cannot carry safely (a removal, a variable, a YAML anchor, a key outside the families it
  copies, an edit to another old file) stops it, with the reason and nothing written; write
  `compose.override.yml` by hand as the message says, commit, run it again, and the same proof
  checks your file. An app with no `.oliva-app` gets its identity in the same run. Until it is
  done, `verify` (step `compose-layout`) and `doctor` say so, and both deploys stop first, with the
  running stack untouched.
  **If the merge is run by a `sync.sh` older than 1.14.0** (any app on 1.7.0 to 1.13.2), a
  conflict in `docker-compose.override.yml` is labelled `[MANUAL]`, "keep the app's and bring
  Oliva's". Do not follow it: `git rm` that file (and any other `docker-compose*.yml` in
  conflict), and take Oliva's version (`git checkout --theirs`) of a `compose.*` file git paired
  with it. Kept, the old override is loaded silently by a bare `docker compose` next to the new
  files; your edits are carried from history either way.

- [merge] **If the app is on 1.13.0 or 1.13.1**, its `sync.sh` stops right after git's merge summary,
  with no message, before anything of this section runs: follow `## 1.13.2`'s action first (the merge
  happened; finish it by hand), then `./oliva init --adopt` as above.

- [host] **The deploy that brings this version** is run by the previous `deploy.sh`, which still names
  `docker-compose.yml`: after its `git pull` that file is gone, so its build fails and it aborts **before
  `down`**, saying "the build failed" (measured: nothing stopped, the app kept serving). Then run
  `SKIP_PULL=1 ./scripts/deploy.sh` (and `SKIP_PULL=1 ./scripts/deploy-staging.sh` where staging runs):
  the new script deploys. Doing it straight after `git pull` skips the misleading failure. From 1.14.0
  on, a deploy whose pull changed the scripts runs itself again with the new code.

- [host, guard: env] **Where staging runs** (a host with `.env.staging`): `./oliva env init`, then
  `SKIP_PULL=1 ./scripts/deploy-staging.sh`. Until 1.14.0 staging ran on production's `APP_SECRET`,
  `JWT_PASSPHRASE`, Mercure keys and JWT key pair, so a token staging signed was valid in production.
  `env init` gives staging its own, in `.env.staging` and `secrets/jwt-staging` (staging's users log in
  again). Also set in `.env.staging` every variable of the app's `env.manifest` (and what
  `compose.app.yml` interpolates), even to production's value: staging no longer inherits them unseen.
  Until then `env check --staging`, `verify`, `doctor` and the staging deploy (before `down`) say which.

**What changed**

- The compose layout (phase D of the backend slot). `scripts/lib/compose-files.sh` builds every
  stack's file list; `compose.app.yml` is loaded last in every stack, `compose.override.yml` in dev.
- `./oliva init --adopt` also adopts the compose layout (`scripts/oliva/adopt-layout.sh`); an app
  born on 1.14.0 records it in `.oliva-app` (`compose_layout=1.14.0`).
- `scripts/lib/compose-layout.sh`: the guard behind `verify`'s step `compose-layout`, a `doctor`
  line and the deploys' first check. Oliva's compose files are checked against
  `scripts/oliva/compose-layout.sha256`: an edit there (git can carry one with no conflict) is red.
- `sync.sh start` labels a conflict in an old compose file `[LAYOUT]` and names `init --adopt`.
- `compose.app.yml` is an identity path: a sync keeps the app's.
- `env check` reads each of the app's manifest rows on the service its SLOT names, and refuses a value of
  an app's service (or of the frontend, gateway, hub) that equals or contains one of Oliva's secrets, under
  any name and anywhere in the service, and a bind of `./secrets`, unless a `share` row declares it.
- Staging's own secrets and key pair (X36): `env init` (`--staging` creates `.env.staging`),
  `compose.staging.yml` mounts `secrets/jwt-staging`; `env check --staging`; staging checked against
  production (secrets, the app's variables, the database), failing closed when production does not resolve.
- `scripts/lib/shared-names.sh` (X35): on shared infra, another project's container answering a name this
  stack resolves (its database and broker hosts, `MERCURE_URL`, the gateway's upstreams, the app's services)
  stops the deploys before `down`; `verify` step `names`, a `doctor` line. Infra's project: `infra`, or
  `OLIVA_INFRA_PROJECT` in `.env`.
- CI (Oliva's workflow, synced): the builds take their files and targets from `./oliva compose-files <stack>
  --github-output` (no fixed target list: a service your layer builds is built, `OLIVA_STACK` passed per
  step); `verify`'s layer step runs after the smoke stack is up (`OLIVA_VERIFY_ONLY=layer`); the Dockerfiles
  your layer builds are linted by hadolint, never blocking; `env-contract` also checks the staging stack.
  Your own tests of your services go in a workflow of your own (`.github/workflows/<app>.yml`).
- `scripts/oliva/deps.sh audit` and `scan-images` also scan the images of the services your layer adds:
  pulled ones by reference, built ones by name where they were built; an image with no version tag (or
  `:latest`) is announced.
- `OLIVA_VERIFY_ONLY="<step> …"` runs only the steps of `./oliva verify` it names.
- `./oliva compose-files <stack> --files` exited 1 on every stack (its output was right): it exits 0.
- Docs: the guide's new section "The app's compose layer" (which file is whose, what is refused and why,
  images, secrets and `share`, staging, a PDF-renderer example proven end to end); every command in
  `docs/oliva/` and the README takes its files from `./oliva compose-files`; the services table no longer
  says to remove a block of Oliva's file. `./oliva help` and an app's `AGENTS.md` name the new files.

## 1.13.2 — 2026-12-03

> **`sync.sh start` no longer dies silently after the merge in an app with the default backend.**
> In 1.13.0 and 1.13.1 the slot rule's helper returned the status of its last test, false when no
> slot is replaced, and the script stopped under `set -e` right after git's merge: exit code 1, no
> message, and none of what follows the merge (the identity rule's files amended into the merge
> commit, the conflict list, the drift list, the next steps). Apps with `backend=custom` were not
> affected.

**Action required in the app**

- [merge, slot: backend=default] Only if the app is on 1.13.0 or 1.13.1: the sync that brings this
  version is run by your current, broken `sync.sh`, so it stops right after git's merge summary
  with no message. The merge itself happened. If it was clean: `git status`, then
  `git commit --amend --no-edit` when the identity rule left staged files (your `README.md`,
  `AGENTS.md`… restored), then `scripts/oliva/sync.sh verify`. If it conflicted: `git status`
  lists the conflicts the script did not print; resolve them as usual. From this version on, the
  sync runs to its end.

**What changed**

- `scripts/oliva/sync.sh`: `slot_paths_custom` returns 0 (friction X33).
- `tests/sync-slot-rule.sh` (Oliva's own) keeps each sync's exit code and asserts it ran to its last
  step, in default and custom apps. Before, four of its checks were green on a sync that had died:
  "no override notice" held because the script never reached the notice.

## 1.13.1 — 2026-12-02

> **The conformance verdict applies to the image `verify` and the deploys build, everywhere.** Two
> bugs, found by 1.13.0's first CI run, made `verify` say "not tested for THIS image" right after a
> CONFORMANT run, and failed the CI job of every app with its own backend:
> - with Docker's containerd image store, the image ID changes on every build, even fully cached
>   (the index carries a provenance attestation with timestamps); 1.13.0 tied the verdict to it;
> - with `COMPOSE_PROJECT_NAME` set (Oliva's CI sets `oliva-ci`), `./oliva conformance` built and
>   tested `<directory>-backend:prod`, while `verify` built `<COMPOSE_PROJECT_NAME>-backend:prod`.
> Neither showed on the maintainer's machine (classic store, no project name exported).

**Action required in the app**

Nothing. A verdict written by 1.13.0 still applies on the classic store; on the containerd store,
run `./oliva conformance` once.

**What changed**

- The verdict is tied to what the image is: a hash of its layers and its config (command,
  entrypoint, env, healthcheck, labels). A rebuild from cache of the same code is the tested image;
  changed code or configuration is not. `.oliva/conformance-state` gains `image_identity=`.
- `./oliva conformance` builds this checkout's prod image under the caller's
  `COMPOSE_PROJECT_NAME`, the name `verify` and the deploys use; its own harness stays hermetic.
- `tests/image-identity.sh` (Oliva's own) proves the first on both stores, the containerd one in a
  Docker-in-Docker daemon with the snapshotter turned on; `tests/custom-backend/ci.sh` run with and
  without `COMPOSE_PROJECT_NAME` proves the second.

## 1.13.0 — 2026-12-02

> **A replaced backend, declared.** Phase C of the backend-slot epic. An app can be born with its
> own backend (`./oliva init --backend=custom`); every tool reads that state, a sync never writes
> into its `backend/`, and its image is tested from outside on every deploy. For apps that keep
> the default backend: the deploys test the image before stopping anything, bind mounts no
> longer create their source, and the realtime relay has a profile of its own.

**Action required in the app**

- [merge] `docker-compose.override.yml` (shared) now writes every bind mount in the long syntax
  with `bind: { create_host_path: false }`. Where the app edited its backend blocks, the merge
  conflicts: take Oliva's version and put back what is yours. A mount the app added in the short
  syntax (`- ./plan/fixtures:/app/plan/fixtures:ro`, say) keeps working as it is; it is checked
  by the same guard, and the long syntax is recommended for it too.
- [local, guard: mounts] Every bind-mount source of the stack must exist: a missing one used to
  become a root-owned directory hiding the image's files, and now makes `up` fail. `./oliva verify`
  (step `mounts`), `doctor` and the deploys name it and say the fix, including directories Docker
  already made in an earlier `up`.
- [local, guard: queue] An app that publishes realtime updates (the default backend, through the
  bus) adds `realtime-relay` to `COMPOSE_PROFILES` in its `.env`: `COMPOSE_PROFILES=realtime,realtime-relay`.
  The relay used to start with `realtime`; without the new profile it does not start, and updates
  would pile up. `verify` and the deploys stop on it ("REALTIME WITH NO RELAY") until it is there.
- [host, guard: queue] The same in the `.env` of every host that deploys the app.
- [host] The gateway's upstream knobs (`GATEWAY_BACKEND_UPSTREAM`, `GATEWAY_REALTIME_UPSTREAM`,
  `GATEWAY_FRONTEND_UPSTREAM`) now take effect: until this version a line setting one in a `.env`
  was ignored, with no error (friction X26). If this machine's `.env` sets one, that route now goes
  there: check that it is what you want, or delete the line. One that goes nowhere (a name that is
  not a service of a standalone stack, `frontend:3000` outside dev) stops the deploy before
  anything is stopped. Staging reads `STAGING_GATEWAY_*` instead, never the production ones.

**What changed**

- **The gateway's upstream knobs work** (friction X26; design: step 10b of the backend-slot runbook
  C). `docker-compose.yml` interpolates `GATEWAY_*_UPSTREAM` into the gateway (defaults: `backend:80`,
  `realtime:80`, `frontend:80`; `frontend:3000` in dev), and staging interpolates its own
  `STAGING_GATEWAY_*`, unset = Oliva's services. `env check`:
  - errors on an upstream that goes nowhere (deploys stop before `down`), and warns on shared infra
    for a name that may be another project's alias on `proxy_net`;
  - warns when a knob in `.env` loses to a compose file or to the shell;
  - on staging, announces a production knob staging does not mirror, and staging sharing
    production's backend or hub;
  - reads `https://host`, `[v6]:port` and several upstreams in one value (it took `https` for a host).
  In production a knob can only point out of the stack: the deploys run Oliva's compose files only
  (an app's own service inside the production stack is friction X27). The upstream receives the
  client's `Host` header. The agent guide has a section on it ("Pointing the gateway elsewhere").
- **A Mercure hub outside the stack works**: the gateway's realtime upstream pointing out of the
  stack counts as the hub. The realtime guards let it through (they used to tell you to do exactly
  that, then abort anyway), announce it on every run, and `env check` errors while `MERCURE_URL`
  still points at Oliva's hub (`realtime`, `localhost`, `backend`). Keep the `realtime-relay`
  profile; drop `realtime`.
- `sync.sh`: in an app with `backend=custom`, the note about `docker-compose.override.yml` appears
  only when Oliva changed the blocks of the backend services, not for a change to the gateway or the
  frontend.
- **The image gate**, in `deploy.sh` and `deploy-staging.sh` after `build` and before `down`,
  and in `verify` (step `gate`): the backend image about to run must have every command its
  services run, no `oliva-seed` or `oliva-probe` in prod, a `/health` answering with no database,
  a `HEALTHCHECK` declared and passing inside it, and honour `SIGTERM`. It replaces the grep for a
  Symfony `/health` route. The default backend passes it (2–3 s per deploy).
- `verify`: step `tests` runs `oliva-test` in the dev backend (the default's prepares the test
  database and runs PHPUnit); `scripts/lib/test-db.sh` is gone, it lives inside `oliva-test`.
  `OLIVA_VERIFY_SKIP=phpunit` and `OLIVA_CI_SKIP` containing `phpunit` still skip it. `health` and
  `mercure` are checked from the gateway container; `gateway` and `mercure` use the port this
  stack's gateway publishes (friction X23: a second app's `verify` tested the first app's gateway).
- `./oliva conformance` builds prod through Compose (the image tested is the image deployed),
  keeps its verdict in `.oliva/conformance-state`, and tests trusted proxies (D1) and draining
  (D2) through probes the default's staging and dev images carry (`oliva-probe`, `/_oliva/slow`).
- `doctor` reads the backend's UID from `/proc` (no `id` needed in the image).
- `./oliva init --backend=custom`, the contract card, the slot rule of `sync.sh`
  (`scripts/oliva/slot-paths.txt`), the card's declarations in the queue, realtime and cron
  guards, slot-aware `verify`, `doctor` and CI, and a control backend in Oliva's own CI. For an
  app that keeps the default backend none of this asks anything. The contract,
  `docs/oliva/backend-contract.md`, has the whole picture ("Your own backend").
- An upgrade action can carry `slot: backend=default|custom`: it is pending only for apps in that
  state, and shown to the others marked "not this one".
- `deploy-staging.sh` runs `env check` before `down`, as `deploy.sh` does (it never did): an
  environment that is not fit now aborts the staging deploy with the running stack serving.
- `.env.staging.example` carries a plain `DATABASE_URL`. Under `backend=custom`, `env check`
  errors on a `DATABASE_URL` with Doctrine's `?serverVersion=`/`charset=` (libpq refuses them, so
  `migrate` would fail after `down`); `~/infra`'s `provision-postgres.sh` still prints that form.
- `./oliva env init` re-derives a `DATABASE_URL` written before 1.12.0 (with `?serverVersion=…`)
  when it rotates `POSTGRES_PASSWORD`; it used to leave the old password in the URL.
- Under `backend=custom` the FrankenPHP guards (`worker-image`, `worker-env`) say nothing.
- `oliva-test` keeps PHPUnit's cache in `var/cache/phpunit` when `/app` is not writable (dev runs as
  your user): the `.phpunit.result.cache` warning on every run is gone.

## 1.12.1 — 2026-11-27

**Action required in the app**

None. Nothing here asks anything of an app.

**What changed**

- `deploy.sh` and `deploy-staging.sh` build first, then `down`, then `up --no-build --wait`
  (friction X21). A build that fails (network, registry, a broken Dockerfile) now aborts with
  the running stack still serving; before, it failed after `down` and left the app down.
- The `realtime` transport sets `redeliver_timeout: 300` (X18): an update left behind by a
  relay that was killed mid-publish is taken again after five minutes, not an hour.
- Dev only (X19): `backend/frankenphp/dev-cache-heal.php`, loaded by `20-app.dev.ini`, drops a
  compiled Symfony cache saved in the same second as a file it tracks, once per worker start.
  The dev stack mounts it; a dev image needs a rebuild to carry it.
- Dependency cycle of 2026-11-26: Symfony 7.4.24 (closes 13 composer advisories), PHP 8.3.37,
  FrankenPHP 1.14.0. `deps.sh` no longer reads a stage name in a multi-stage Dockerfile as a
  base image (X22).

## 1.12.0 — 2026-11-20

> **The backend contract, written and tested.** Phase B of the backend-slot epic
> (`docs/roadmap/epics/E-backend-slot.md` in Oliva's repository; apps do not carry it).
> `docs/oliva/backend-contract.md` says what any backend must do, should do and declares;
> `./oliva conformance` tests a backend image against it from outside, and CI runs it on every
> push. The build targets lose their FrankenPHP names, seeding gets its own entrypoint
> (`oliva-seed`) that the production image cannot have, and five defaults are fixed: trusted
> hosts, a plain `DATABASE_URL`, a fast-failing `oliva-migrate`, the gateway's own errors in
> JSON, and the gateway's proxy trust following the topology.

**Action required in the app**

- [merge, guard: backend] The backend's build targets are now `dev`, `prod` and `staging`
  (were `frankenphp_dev`, `frankenphp_prod`, `frankenphp_staging`). `docker-compose.override.yml`
  (shared) takes Oliva's `target: dev`. A service of the app's own that builds
  `backend/Dockerfile` also names the new target and adds the `oliva` build context:
  `additional_contexts: { oliva: ./scripts/oliva }`. Until then `verify` (step `backend`) and
  `deploy*.sh` stop before anything else, naming the service and the fix (the build alone
  would fail after `down`, the missing context with a misleading "pull access denied").
- [decision, guard: env] Set `SYMFONY_TRUSTED_HOSTS` on each production host's `.env` to the
  app's domain as a regex, keeping `localhost`: `'^(localhost|example\.org)$'`. Empty, any
  `Host` is accepted and a forged one ends up in absolute URLs (a reset link, a redirect).
  `env check` warns on a production stack while it is empty, and errors on a value without
  `localhost` (the healthcheck calls it: the backend would never be healthy).
- [host] Only for a **standalone** production stack (not the shared-infra overlay) with a
  reverse proxy in front of the gateway: set `GATEWAY_TRUSTED_PROXIES` in that host's `.env`
  to the proxy's address. The standalone gateway now trusts no proxy, so behind an
  undeclared one every client would look like the proxy (one IP for everyone: an IP-based
  login throttle locks out all users together). Nothing can tell from the stack whether a
  proxy sits in front: acknowledge with `./oliva ack` once checked. No known app runs in
  production today.

**What changed**

- **The backend contract** (`docs/oliva/backend-contract.md`): mandatory clauses (image
  targets, `/health` on `:80` without I/O, `oliva-migrate`, `oliva-seed`, SIGTERM),
  recommended (logs on stdout, a plain database URL, trusted hosts, a JSON error envelope),
  declared (trusted proxies, draining, request isolation); the backend-tied slots, the valid
  combinations, CORS, schema ownership.
- **`./oliva conformance [<image> [--staging <image>]]`**: K1–K10 against any backend image,
  in a throwaway harness (`<app>-conformance`, no host port, always removed). `--keep`,
  `--down`, `--db-url-suffix`. About a minute and a half. **CI job `conformance`**: builds the
  `prod` and `staging` images and runs it. It goes red when the app's backend breaks a
  mandatory clause, for example a `/health` that queries the database. All known apps use
  Oliva's `HealthController`.
- **`oliva-seed`** (the Seed clause): in the `dev` and `staging` images only. Runs
  `doctrine:fixtures:load` with the environment's group (`OLIVA_SEED_GROUP` picks another);
  it replaces the data. `deploy-staging.sh` uses it. `fixtures:load` still works as before.
- **Build targets** `dev`/`prod`/`staging`. `frankenphp_upstream` and `frankenphp_base`
  stay (internal).
- **The `oliva` build context:** the public-secrets list moved from `backend/frankenphp/` to
  `scripts/oliva/known-public-secrets.sha256`; the backend and realtime builds read it through
  a named context (`x-backend-build` in `docker-compose.yml`). New guard `build_guard` (verify
  step `backend`, deploys before `down`).
- **`SYMFONY_TRUSTED_HOSTS`** declared in the manifest and `.env.example` (empty).
- **`DATABASE_URL` without `?serverVersion=…&charset=…`** for a new `.env` (libpq and every
  non-PHP driver refuse those parameters); the charset moved to `doctrine.yaml`. An existing
  `.env` keeps working and is left alone. `~/infra`'s `provision-postgres.sh` still prints the
  old form: fine for the default backend, drop the parameters for any other client.
- **`oliva-migrate` fails fast** (0–1 s instead of about a minute) on a wrong password, an
  unknown database or role, and prints the driver's error as its last line. An unreachable
  host is still retried.
- **The gateway's own 502/503/504** on `/api*` and `/health` are JSON
  (`{"error":"backend unavailable","status":502}`) with the security headers; a 5xx the backend
  returns passes untouched. The default backend's own errors are still HTML (friction X20).
- **Gateway proxy trust by topology:** standalone production `127.0.0.1/32`, shared infra
  `private_ranges`, dev unchanged; `env check` warns when a standalone production gateway is
  widened.

## 1.11.0 — 2026-11-20

> **The backend honours its own contract.** Phase A of the backend-slot epic
> (`docs/roadmap/epics/E-backend-slot.md` in Oliva's repository; apps do not carry it).
> Migrations leave the server's entrypoint for a one-shot `migrate` service that every PHP
> service waits for, so a failed migration fails the deploy instead of deploying as OK with
> the backend in a restart loop. Deploys wait for
> every healthcheck, and the backend's healthcheck is its own `GET /health`. Worker and relay
> stop gracefully on SIGTERM. The JWT key pair is created by `./oliva env init`, in
> `./secrets/jwt` in every environment. Dev runs FrankenPHP worker mode, like production.

**Action required in the app**

- [local, guard: env] Run `./oliva env init` once in the development checkout. It moves the
  dev JWT key pair from `backend/config/jwt` to `secrets/jwt` (same keys, nobody is logged
  out) and gives back a `secrets/jwt` left root-owned by an earlier local production run.
  Until then `env check`, `verify` and `doctor` are red ("the JWT key pair is still in
  backend/config/jwt…"). Afterwards `env check` may suggest deleting a leftover
  `backend/config/jwt`: the backend no longer reads it.
- [host, guard: env] The same on each host that deploys. The keys are already in
  `secrets/jwt` there; `env init` gives them to the host user if a container created them as
  root. `deploy*.sh` abort before `down` while the pair is missing or unreadable.
- [local, guard: backend] Keep a `GET /health` route (Oliva's `HealthController`): it is now
  the backend's healthcheck, and the deploys wait for it. `verify` and `deploy*.sh` stop
  before anything else when it is gone. All known apps have it.
- [merge] `docker-compose.override.yml` (shared) gains the `migrate` service, the
  `./secrets/jwt` mounts and the `worker.dev.Caddyfile` mount. An app that added its own
  services there keeps them and takes Oliva's blocks.
- [local, guard: worker-mode] Never define `FRANKENPHP_CONFIG` in `.env`: an empty value
  turns dev worker mode off. `verify` step `worker-mode` is red when it is off.

**What changed**

- **`migrate` service** (`oliva-migrate`, `backend/frankenphp/migrate.sh`): waits for the
  database, runs `doctrine:migrations:migrate --all-or-nothing`, exits. Backend, scheduler,
  worker and relay depend on it with `service_completed_successfully` (the scheduler waited
  for nothing but the database until now). `docker compose up -d` runs it again: that is how
  a new migration is applied in dev. `doctor` shows its last run. The backend's entrypoint no
  longer waits for the database, migrates or generates keys; a `docker compose run backend
  bin/console …` no longer migrates as a side effect.
- **Loud deploys:** `deploy*.sh` run `up -d --build --wait` (bounded by
  `OLIVA_DEPLOY_WAIT_TIMEOUT`, default 300 s) and print the logs of `migrate`, `backend` and
  `gateway` on failure. `deploy-staging.sh` no longer migrates by hand.
- **Healthcheck:** the backend image checks `GET /health`, not Caddy's admin `:2019/metrics`.
- **Signals:** `pcntl` in the image. Worker and relay finish the message in hand on SIGTERM
  instead of being killed after 10 s. A handler longer than `WORKER_STOP_GRACE_PERIOD`
  (default `10s`, project `.env`) is still killed and redelivered: handlers must be
  idempotent. A signal also cuts `sleep()` short.
- **JWT keys:** `./secrets/jwt` in every environment, made by `env init`, owned by the host
  user, mounted read-only into backend, worker, scheduler and relay (the worker and the
  relay had none in production).
- **Dev worker mode:** a watcher restarts the workers on changes under `src/`, `config/`,
  `.env`, `public/index.php`. Code shows up in under a second. State kept between requests
  (statics, services without `ResetInterface`) now leaks in dev, where it can be seen.
  Symfony judges its caches fresh by whole seconds: a config file saved in the same second
  as a recompile can be missed; `doctor` and `verify` (`dev-cache`) detect it and print the
  fix.
- **`sync.sh check` no longer dies silently** on an app far behind (friction X17): a
  `git log | head -1` under `pipefail` exited 141 before printing anything, and `doctor`
  showed it as "not available". Every `| head` in Oliva's scripts is now `sed -n`, a CI job
  forbids new ones, and `doctor` names the signal when a step is killed. **An app still on
  an older Oliva runs its own old `check`:** if it prints nothing, go straight to
  `scripts/oliva/sync.sh start` (it works; measured on an app 83 commits behind). After the
  sync the app has the fixed script.

## 1.10.0 — 2026-11-19

> **The Mercure hub becomes its own service.** Until now Mercure ran inside the
> backend (a block in its Caddyfile), always on. From 1.10.0 it is a standalone
> `realtime` service (the official `dunglas/mercure` image with Oliva's config),
> opt-in behind a `realtime` profile — like `queues` and `cron`. The backend no
> longer publishes to the hub inline: it dispatches the update on the message bus
> and a `realtime-relay` delivers it, so a request never waits on the hub and an
> update is not lost if the hub restarts. The relay rides a Doctrine/PostgreSQL
> transport (not RabbitMQ: realtime must not pull in the `queues` profile).

**Action required in the app**

- [local, guard: queue] If the app publishes to Mercure (any code using
  `Symfony\Component\Mercure`), enable the profile in this machine's `.env`:
  `COMPOSE_PROFILES=realtime` (combine with others, e.g. `realtime,queues,cron`).
  Without it the gateway answers 502 on `/.well-known/mercure` and dispatched
  updates pile up in the database. `verify` and `deploy*.sh` catch it
  (`realtime_guard`). An app that does not use Mercure does nothing.
- [merge] `docker-compose.yml` and all overlays gain `realtime` and
  `realtime-relay`; `backend/config/packages/messenger.yaml` gains the `realtime`
  and `realtime_failed` transports and the `Update` route;
  `backend/config/packages/doctrine.yaml` gains a `schema_filter`. An app that
  extended any of these re-applies its changes on the new structure.
- [merge] `backend/composer.json`/`.lock` add `symfony/doctrine-messenger`. Run
  `composer install` (or rebuild the backend image) so the relay has it.
- [local, guard: env] `MERCURE_URL` in `.env.backend` now points at the
  hub by name: `http://realtime/.well-known/mercure` (it was `http://localhost/...`).
  The sync brings the tracked default; if a host `.env` overrode it, update it.
  Leaving it at `localhost`/`backend` makes the backend publish to itself —
  `env check` errors, `verify` is red, the deploys abort before `down`.
- [decision] Publishing from a handler or command is now `MessageBusInterface::dispatch(new Update(...))`,
  the documented path; `HubInterface::publish()` still works for an update that
  must be sent inline. The app decides per update which it wants.
- [host] Shared infra: nothing new to provision — the relay uses the app's own
  database, and the hub needs no external resource. Just enable the `realtime`
  profile in the host `.env` if the app uses Mercure.
- [local] After upgrading, a dev checkout may keep an orphan
  `backend/var/caddy-data/caddy/mercure.db` from the embedded hub. Harmless;
  delete it if you like.

**What changed**

- `realtime/`: `Dockerfile` (the hub image + Oliva's Caddyfile + a key-guard
  entrypoint), `Caddyfile` (compat mode, bolt history cap, admin on localhost),
  `docker-entrypoint.sh`. Owned by Oliva.
- `backend/frankenphp/realtime-relay.sh` → `oliva-relay`: the relay command.
- `backend/frankenphp/Caddyfile`: the `mercure` block is gone.
- `backend/frankenphp/docker-entrypoint.sh`: drops the embedded-hub empty-key
  check and `MERCURE_PUBLISHER_JWT_KEY` from the production secret list (the hub
  owns both now); the backend still checks `MERCURE_JWT_SECRET` (it signs).
- `backend/frankenphp/consume-messages.sh`: the `queues` worker excludes the
  realtime transports (they are the relay's).
- `scripts/lib/queue-guard.sh`: new `realtime_guard`. `scripts/lib/env-check.sh`:
  reads the hub, flags a secret leaked to it, errors on `MERCURE_URL` pointing at
  the backend. `scripts/oliva/verify.sh`: the `mercure` step runs through the
  gateway and is skipped when the profile is off.
- `scripts/oliva/init.sh`: `--demo` enables the `realtime` profile.
- `.github/workflows/ci.yml`: bakes `realtime`, runs with the profile, checks the
  prod relay. `scripts/oliva/deps.sh`: tracks the hub base image.
- `REALTIME_HISTORY_SIZE` (optional): how many events the hub keeps for reconnects.

## 1.9.0 — 2026-11-19

> **The gateway becomes its own container.** Until now routing (`/api`, `/health`,
> `/.well-known/mercure`), the Content-Security-Policy and trusted-proxy handling
> all lived inside the `frontend` service — and in dev the Vite proxy did the
> same work a second time, with one well-known bug: `GET /health` on the dev
> frontend answered HTML, not JSON. From 1.9.0 one `gateway` service
> (`gateway/Dockerfile` + `gateway/Caddyfile`, Oliva-owned) is the edge in every
> environment: it publishes the only HTTP port, owns the CSP (one base policy;
> dev adds `'unsafe-inline'` to `style-src` via `GATEWAY_CSP_STYLE_EXTRA`) and
> keeps a local `/gateway-health` even when every upstream is down. The
> `frontend` stops routing and becomes a plain static upstream; the backend
> image bakes `SYMFONY_TRUSTED_PROXIES=PRIVATE_SUBNETS` so the real client IP
> reaches Symfony across the new hop.

**Action required in the app**

- [merge] `docker-compose.override.yml`, `docker-compose.prod.yml`,
  `docker-compose.shared-infra.yml` and `docker-compose.staging.yml` add a
  `gateway` service and move / drop entries on `frontend` and `backend`. An app
  that extended any of them re-applies its extensions on the new structure.
- [local, guard: dev-ports] `BACKEND_PORT`/`FRONTEND_PORT` in `.env` no longer
  do anything: the gateway publishes the only HTTP port. Set `GATEWAY_PORT` in
  `.env` to pick a different host port in dev, and remove the two old lines.
  `./oliva verify` and the deploy scripts call `dev-ports`, which says so.
- [decision] The app's URL in dev is now `http://localhost` (the gateway), not
  `http://localhost:3000`. Links, docs and bookmarks referring to `:3000` need
  updating. A fork's own `frontend/vite.config.js` with a `proxy` block is
  harmless and can be dropped: the gateway now routes those paths.
- [decision] An app's own Symfony `framework.trusted_proxies` configuration
  keeps working: explicit config wins over the image's env default. Only drop
  it if the default (`PRIVATE_SUBNETS`) is what you wanted.
- [decision] Per-app gateway routes go in `gateway/app.d/*.caddy` (app-owned).
  See `gateway/app.d/example.caddy` for the shape.
- [host] Shared infra: nothing changes in this release. The `<app>-gateway`
  alias exists on `proxy_net` alongside a transitional `<app>-frontend` alias
  so an existing `infra/caddy/Caddyfile` keeps working. Repoint infra's
  Caddyfile at `<app>-gateway` on the next edit; a later Oliva release will
  remove the transitional alias (with another labelled action here).

**What changed**

- `gateway/Dockerfile`, `gateway/Caddyfile`, `gateway/app.d/example.caddy`: the
  new edge Caddy. Owned by Oliva (`scripts/oliva/owned-paths.txt`).
- `frontend/Caddyfile`: shrunk to a plain static `file_server`. CSP, routing,
  compression, logging and `trusted_proxies` moved to the gateway.
- `frontend/vite.config.js`: no more `proxy`, `VITE_API_URL` or `hmr.clientPort`
  (Vite 6 defaults the HMR port to the page's own, now the gateway's).
- `backend/Dockerfile`: bakes `ENV SYMFONY_TRUSTED_PROXIES=PRIVATE_SUBNETS`.
- `scripts/lib/env-check.sh`: reads the gateway's resolved env, flags a secret
  reaching the gateway, reports a slot `REPLACED` when `GATEWAY_*_UPSTREAM`
  points away from Oliva's defaults, and errors on an empty
  `SYMFONY_TRUSTED_HEADERS` (Symfony throws at boot).
- `scripts/oliva/verify.sh`: new `gateway` step asserts `/gateway-health`,
  `/health` JSON, `/` HTML and the CSP header through the gateway.
- `.github/workflows/ci.yml`: bake target `gateway`; `/health` now asserts
  `application/json` so an HTML-answering regression is loud.
- `scripts/deploy.sh`: on a failed `up`, prints the gateway log too.
- `scripts/oliva/deps.sh`: `base_images()` reads `gateway/Dockerfile`.
- `scripts/lib/upgrade-guards.sh`: new `dev-ports` guard.

## 1.8.0 — 2026-11-17

> **Queues work in production, and dev stops writing files as root.** Until now the queue
> worker existed only in dev: an app with queues in production enqueued messages that nothing
> consumed. From this version every environment runs it with the `queues` profile, and the
> deploys refuse the setups that lose messages silently. Dev also gets host ports from
> variables (two apps at once) and runs the backend as your user.

**Action required in the app**

- [merge] `docker-compose.override.yml`: the `worker` service moved to `docker-compose.yml`.
  If your override has a `worker` block, keep only your dev additions (mounts, environment)
  and drop `profiles`, `command`, `restart`, `env_file`, `depends_on`, `healthcheck` and
  `networks`: they come from the base, and a `command` left there overrides `oliva-consume`
  and `WORKER_CONSUME_ARGS`. The `scheduler` block loses its `healthcheck` the same way.
- [merge] `backend/.gitignore`: `var/` becomes `var/*` plus `!var/.gitkeep`, and
  `backend/var/.gitkeep` arrives. Keep both: the dev backend bind-mounts `backend/var`, and
  without the file Docker creates the directory as root.
- [local] The dev backend, scheduler and worker run as `${HOST_UID:-1000}:${HOST_GID:-1000}`.
  If `id -u` or `id -g` is not 1000 on this machine, set `HOST_UID`/`HOST_GID` in `.env`.
  `./oliva doctor` ("usuario del backend (dev)") says when they don't match.
- [local] Give back to your user what the old root containers wrote:
  ```bash
  docker run --rm -v "$PWD/backend:/b" alpine chown -R "$(id -u):$(id -g)" \
    /b/config /b/migrations /b/src /b/tests /b/var
  ```
  Without it the backend may not read `config/jwt/private.pem` (root, mode 600): nothing fails
  at boot, every login does. `./oliva doctor` ("archivos de root (dev)") lists them.
- [host, guard: queue] If the app routes messages to an asynchronous transport:
  `COMPOSE_PROFILES=queues` (or `queues,cron`) in the `.env` of every host that runs it.
  Production now starts a worker with it, and `deploy*.sh` abort without it.
- [host] Shared infra with queues: a vhost of its own per app and per environment, from
  `~/infra`: `./scripts/provision-rabbitmq.sh <app> <app>_user` (its `RABBITMQ_DSN` in `.env`)
  and `./scripts/provision-rabbitmq.sh <app>_staging <app>_staging_user` (in `.env.staging`).
  Every app inherits the same queue names: on a shared vhost a worker consumes someone else's
  messages. The deploys abort on the default vhost and when staging shares production's.

**What changed**

- **Queue worker in every environment** (`docs/roadmap/epics/E-queue-slot.md`): service of the
  base stack behind `queues`; command `oliva-consume` (every transport except the failure one,
  whose name it asks Symfony for; recycled hourly or at 128M); `WORKER_CONSUME_ARGS` in
  `.env.backend` replaces its arguments; it starts after a healthy, migrated backend and never
  runs the entrypoint's setup.
- **Healthchecks of their own for `worker` and `scheduler`.** They inherited the image's HTTP
  check, which always fails without FrankenPHP: the production scheduler was `unhealthy`.
- **Queue guards** (`scripts/lib/queue-guard.sh`): async routes with no worker, a worker on the
  default vhost of an external broker, staging on production's vhost → the deploys abort
  before `down`; `verify` step `queue`; `doctor` step "colas". `OLIVA_QUEUE_CONSUMER=external`
  declares a consumer outside the stack. `.env.staging.example` asks for its own vhost.
- **Dev ergonomics** (friction log T4, T7, T5): host ports from `BACKEND_PORT`,
  `FRONTEND_PORT`, `DB_PORT` and the RabbitMQ ones; the backend containers run as the host
  user, with `backend/var` bind-mounted and Caddy's storage under it; `phpunit.dist.xml` is
  mounted, and `doctor` ("imagen vs fuente") says when composer files or
  `php-extensions.txt` changed since the image was built.
- **CI:** the `prod-config` job checks the production worker, both healthchecks, and that
  shared infra resolves with `queues`; the test job runs the dev stack as the runner's uid.

## 1.7.0 — 2026-11-15

> **An app is no longer a copy of Oliva.** Until now an app was born with `git clone`, so it
> carried Oliva's own README, `AGENTS.md`, commit log and roadmap, and conflicted with them on
> every sync. From this version Oliva publishes a `release` branch (the framework without
> Oliva's own files), apps follow it, and `./oliva init` gives an app its identity. Crossing
> over is done once per app. After it, a sync brings product files only.

**Action required in the app**

- [merge] **Before** `./oliva sync start`, take Oliva's tooling alone and commit it:
  ```bash
  git fetch oliva-upstream release
  git checkout FETCH_HEAD -- oliva scripts/oliva scripts/lib
  git commit -m "chore: Oliva 1.7.0 tooling before the sync"
  ```
  The `sync.sh` you have does not know the identity rule. Without it, git treats the move of
  Oliva's guide as a rename and carries **your own** `AGENTS.md` into `docs/oliva/agent-guide.md`,
  a file Oliva owns, leaving you without one. With the new script your `README.md`, `AGENTS.md`,
  `agent-commits.md` and `docs/concepts.md` are kept as they are and listed as `[YOURS]`.
- [merge, guard: app] After the merge is committed and before `./oliva sync verify` (its new
  `app` step fails until this is done): `./oliva init --adopt`. It writes the
  marker `.oliva-app`, creates any identity file you lack, and never overwrites or deletes one
  of yours. An `AGENTS.md` or `README.md` still titled "Oliva" is set aside as
  `*.pre-oliva-1.7.md` and a new one is written: move what is yours across, then delete the
  old file. `./oliva doctor` keeps saying so until you do.
- [merge] Your `AGENTS.md` should now hold only what is yours. The framework sections it
  carried (commands, services, shared infra, runbooks, environment contract, sanity checks)
  live in `docs/oliva/agent-guide.md`, imported by its first line. Cut your copies: they will
  not be updated again.
- [decision] The live demo. If you never used it, remove `frontend/src/js/live.js`, its import
  and `initLive` call in `frontend/src/main.js`, and the "live" section of
  `frontend/index.html`. Its backend half changed: `backend/public/live.php` is gone, replaced
  by `backend/src/Controller/LiveController.php` at `/api/live`. If you kept the demo, point
  `PUBLISH` in `live.js` at `/api/live` (the merge does it when you had not edited the file).
  **Removing it means removing `backend/src/Controller/LiveController.php` too** (X45: an
  app that adopts without this step keeps an unauthenticated `POST /api/live` that publishes to
  the hub, reachable by anyone, with nothing left calling it). `./oliva init "<name>"` on a new
  app does this for you; `./oliva init --adopt` does not touch `backend/` and leaves it to you.
- [merge] `backend/phpunit.dist.xml`: keep the new `KERNEL_CLASS` line if you resolve a conflict
  here. Without it the first test that boots the kernel fails before it runs.
- [decision] If `./oliva doctor` now says the repo has no `origin` remote, it has no CI and no
  security alerts of its own, and until this version `doctor` was showing you Oliva's CI
  instead. Add the remote, or accept it knowingly.
- [decision] Oliva's own documents (`docs/roadmap.md`, `docs/roadmap/`,
  `docs/friction-log.md`) are deleted from your repo by this sync. If you had notes in them,
  recover them from your history before you look for them.

**What changed**

- **`release` branch.** `release.sh` builds it at each version: `main` minus the paths in the
  new `scripts/oliva/project-paths.txt`. It refuses, and tags nothing, if `release` would
  differ from `main` in anything else. Tags are on `release`. `sync.sh` fetches `release`
  (`OLIVA_BRANCH` to change it) and falls back to `main`, saying so, on an older upstream.
- **`./oliva init "<name>"`** (`--origin <url>`, `--demo`) for a new app, in a clone of
  `release`; `./oliva init --adopt` for an existing one. Templates in `scripts/oliva/templates/`.
- **The agent guide is product**: `AGENTS.md` → `docs/oliva/agent-guide.md`. Also moved to
  `docs/oliva/`: `concepts.md` (the framework's glossary; an app's own stays at
  `docs/concepts.md`), `qa-y-staging.md`, `sanity-checks.md`. `agent-commands.md` is now owned
  by Oliva.
- **The identity rule in `sync.sh`**: after every merge, `docs/oliva/` is taken from Oliva and
  the app's identity files are restored from its pre-merge commit.
- **`./oliva doctor`** has an "app" line: the app's name and the Oliva it was born on or
  adopted on, what is left of an adoption, or "not initialized".
- **The live demo publishes again.** Since 1.6.0 it signed with a key that no longer exists
  and answered `{"ok":true}` while delivering nothing. `/live.php` is gone from the frontend
  Caddyfile and the Vite proxy.

Smaller fixes out of the friction log (`docs/friction-log.md` in Oliva's repository), in the
same release:

- `./oliva doctor` reads the last CI run from the repo `origin` points at, and says so when
  there is no `origin`. It used to let `gh` pick a remote, which in an app without `origin` was
  Oliva's.
- Integration tests work out of the box: `KERNEL_CLASS` is set in `phpunit.dist.xml`, and
  `./oliva verify` and CI call the new `scripts/lib/test-db.sh`, which creates and migrates the
  test database when a test boots the kernel and does nothing otherwise. An example ships in
  `backend/tests/Controller/HealthControllerTest.php`.
- `./oliva deps audit` ends with a summary table: findings per layer, how many are new since
  the last audit in that checkout, and the next command.
- `release.sh` (Oliva only) refuses to publish when `composer audit` reports advisories or the
  full audit is more than 7 days old.
- README: a "Your first feature" section and `docker compose up -d --wait`; the backend URL
  that answered 404 is gone.

## 1.6.1 — 2026-11-14

> **Security bumps.** Symfony published 14 advisories on 2026-11-04 (trusted proxies, HEAD
> requests bypassing `methods`, forwarded headers in inline fragments, YAML parse times, among
> others), all fixed in 7.4.23. Oliva 1.6.0 shipped on 7.4.21. This version also moves two base
> images to releases that close HIGH/CRITICAL findings.

**Action required in the app**

None. `sync locks` re-applies the Symfony packages to your `composer.lock`, and the next build
picks up the new images. If your app requires Symfony packages Oliva doesn't, run
`./oliva deps audit` after the sync: they move with your own `composer update`, not with Oliva's.

**What changed**

- Composer, within the constraints: Symfony 7.4.21 → 7.4.23, Doctrine ORM 3.7.5 → 3.8.0, DBAL
  4.5.0 → 4.6.0, PHPUnit 12.5.44, Foundry 2.16.0. `composer audit`: clean.
- `caddy` 2.11.7 → 2.11.9 (frontend, production stage).
- `dunglas/frankenphp` 1.13.4 → 1.13.5, PHP stays on 8.3.36.
- CI: the Mercure reachability step no longer waits ~9.5 minutes for the hub to drop the SSE
  stream; it cuts at 5 s and accepts the timeout when the answer was a 200.
- Still reported by the audit, with no pinned release to move to yet: one HIGH in the caddy
  binary (`golang.org/x/net`), kernel headers and zlib in the FrankenPHP base, npm's own
  packages in `node:24-slim` (build stage only) and `gosu` in `pgvector/pgvector:pg15`.

## 1.6.0 — 2026-11-14

> **Security release: rotate your secrets.** Until now `.env.backend` (tracked, and loaded
> *after* `.env`) carried `APP_SECRET`, `JWT_PASSPHRASE` and both Mercure keys. They overrode
> whatever you had put in `.env`, so every app built on Oliva has been running on values that
> are public in git, with no error anywhere. With the Mercure key anyone can sign a publisher or
> subscriber token for your hub; with `APP_SECRET` anything Symfony signs can be forged. If you
> ever ran production like this, treat those four values as leaked. This version moves every
> secret to `.env` (gitignored), generates them for you, and refuses the public ones in
> production. It also carries two security bumps of base images (Caddy 2.11.7, FrankenPHP
> 1.13.4): rebuild to pick them up, and re-pull `pgvector/pgvector:pg15`.

**Action required in the app**

- [merge] `.env.backend`: take Oliva's version (it holds non-secret defaults only). If your app
  added lines to it, keep the ones that are **not** secrets. Move each secret to `.env`, leave
  a placeholder for it in `.env.example`, and declare it in the new `env.manifest`, one line
  each, e.g. `ANTHROPIC_API_KEY  backend  secret  -`. A placeholder left in `.env.backend`
  overrides the real value in `.env`: remove the line there.
- [merge] If your frontend needs a variable that you kept in `.env`, move it to `.env.frontend`
  (non-secret) or to `environment:` in your override. The `frontend` container no longer loads
  `.env`: it was receiving every backend secret.
- [local, guard: env] In your development checkout: `./oliva env init`, then
  `docker compose up -d --force-recreate`. It replaces the public values in `.env` with generated
  ones and re-encrypts your JWT private key with the new passphrase (same key pair, nobody is
  logged out). Database and broker passwords are left alone when their data volume exists; it
  prints how to rotate them. `./oliva verify` fails on its new `env` step until this is done.
- [host, guard: env] On each host, **before** deploying this version:
  ```bash
  git checkout -- .env.backend     # only if you had edited it there (shared infra): first copy
                                   # your DATABASE_URL line into .env, replacing the one in it
  git pull && ./oliva env init && SKIP_PULL=1 ./scripts/deploy.sh
  ```
  `deploy.sh` now aborts **before** stopping anything if a secret is missing, a placeholder or
  publicly known; the running stack keeps serving. If you deploy the usual way instead, that
  first deploy still runs the old script (see 1.5.1), the old stack goes down and the new
  backend refuses to start until `./oliva env init` is run: an outage instead of a warning.
  After rotating: open pages must reload to get a new Mercure token, and anything signed with
  the old `APP_SECRET` (remember-me cookies, signed URLs) stops being valid. JWT logins survive.
- [host] If you back up `JWT_PASSPHRASE` and `secrets/jwt/*.pem` to a password manager, back them
  up again: the passphrase changed and the private key was re-encrypted with it.

**What changed**

- `.env.backend`: non-secret defaults only. `.env` is the only home of secrets and of
  `DATABASE_URL`, shared infra included (the host's `.env` carries the provisioned URL; the
  runbook no longer edits a tracked file). `.env.prod` is gone.
- `./oliva env init`: replaces `cp .env.example .env`. Creates `.env` or repairs it, touching
  only what is missing, a placeholder or publicly known.
- `./oliva env check [--prod]`: verifies what Compose **resolves** for each service, per slot.
  It runs in `doctor`, in `verify` (step `env`) and in CI (job `env-contract`).
- `scripts/oliva/env.manifest` (Oliva's variables) and `env.manifest` (yours, an extension
  point Oliva never changes): slot, kind and how each value is made.
- `scripts/deploy.sh` aborts before `down` on an env error and prints the backend log when
  `up` fails. `scripts/deploy-staging.sh` warns.
- The backend image refuses to start with `APP_ENV=prod` on an empty, placeholder or publicly
  known value of the four secrets, and in any environment without a Mercure key. The Caddyfile
  no longer has a default key.
- CI: the environment comes from `./oliva env init`; new job `env-contract`. If your app has
  secrets a person provides (`-` in `env.manifest`), CI does not require them.
- Details and reasons: `docs/roadmap/epics/E-config-contract.md`, `AGENTS.md` ("Environment
  contract").

## 1.5.1 — 2026-10-24

> Ajustes de 1.5.0 encontrados en la revisión posterior al release. En el repo de Oliva,
> `doctor` iba a listar como pendientes las acciones escritas para los forks después de cada
> release: ahora `release.sh` deja reconocida la versión que publica. Un bloque de código
> pegado al margen dentro de "Acción requerida" ya no se confunde con ítems. Y una precisión
> operativa: `deploy.sh` hace `git pull` mientras corre, y git reemplaza el archivo (inode
> nuevo), así que bash termina ejecutando el script **viejo**. El deploy que trae 1.5.x en un
> host que venía de antes todavía no corre los guards.

**Acción requerida en el fork**

- [host] El primer deploy después de syncear a 1.5.x, en cada host que venga de una versión
  anterior: traer el código antes y deployar sin pull, para que corra el `deploy.sh` nuevo (con
  los guards de cron y worker mode):
  `git pull && SKIP_PULL=1 ./scripts/deploy.sh` (idem `deploy-staging.sh`). Si deployás como
  siempre, ese deploy usa el script viejo y los avisos recién aparecen en el siguiente.

**Qué cambió**

- `scripts/oliva/release.sh`: escribe `.oliva/acked-version` con la versión que publica.
- `scripts/lib/upgrade-guards.sh`: el lint y la lista de pendientes ignoran el contenido de
  bloques de código cercados; `ack` no corta si `UPGRADING.md` no está en `HEAD`.
- `AGENTS.md`: la descripción de `doctor` incluye el paso de acciones de upgrade.

## 1.5.0 — 2026-10-24

> Acciones de upgrade que no se pierden. Hasta acá, `sync.sh` mostraba estas notas solo antes
> del merge: después el fork queda en la versión de upstream y no vuelven a aparecer. Pero las
> acciones de host se hacen después, en otra máquina, al deployar, y `deploy.sh` no mostraba
> nada (además borra `docs/` del working tree del host). Caso real: los pendientes de VPS de
> 1.4.2 (cron) y 1.4.3 (`FRANKENPHP_CONFIG`) en finanzas-ong solo sobrevivieron porque el
> agente los anotó en su memoria. Ahora: (1) las acciones llevan etiqueta de lugar; (2) las que
> tienen guard las chequea la tooling donde vive el estado; (3) las demás se muestran en cada
> máquina (`doctor`, `deploy.sh`) hasta que se reconocen ahí con `./oliva ack`.
>
> Fix incluido: el step `prod-worker` de `verify.sh` daba falso positivo al azar. Usaba
> `config --images backend | head -1`, pero esa lista incluye las imágenes de los `depends_on`
> en orden no determinista (medido: 5 de 6 corridas daban primero `pgvector`). Ahora resuelve
> la imagen del servicio y suma el chequeo del env resuelto.

**Acción requerida en el fork**

Ninguna. El estado (`.oliva/acked-version`, ya gitignored por `.oliva/`) se siembra solo en la
primera corrida, en cada máquina. Los pendientes de host de 1.4.2 y 1.4.3 no se listan (son
anteriores al formato), pero sus guards (`cron`, `worker-env`) los avisan desde el primer deploy
que corra el `deploy.sh` nuevo (ojo: no es el que trae 1.5.0, ver 1.5.1).

**Qué cambió**

- `scripts/lib/upgrade-guards.sh` (nuevo): registro de guards (`cron`, `worker-env`,
  `worker-image`), acciones pendientes por máquina, `ack` y el lint de etiquetas. Sin `jq`
  (corre en el host); lee `UPGRADING.md` con `git show`, no del disco.
- `scripts/deploy.sh`, `deploy-staging.sh`: siembran el estado antes del `git pull` y, al final,
  corren todos los guards y muestran las acciones `[host]` pendientes. Solo avisan, no abortan.
  Reemplaza la llamada directa a `warn_if_cron_inactive` (`cron-guard.sh` ahora devuelve 1 al
  avisar).
- `scripts/oliva/verify.sh`: `prod-worker` = guards `worker-image` + `worker-env` (este último ve
  el `.env` del checkout, que el job `prod-config` del CI no ve).
- `scripts/oliva/sync.sh`: `start` siembra el estado antes del merge; subcomandos nuevos
  `pending` y `ack`. `./oliva ack` (nuevo) y `./oliva doctor` muestra "acciones de upgrade".
- `scripts/oliva/release.sh`: desde 1.5.0, valida las etiquetas de la sección que publica y que
  cada `guard:` exista.

## 1.4.3 — 2026-10-24

> Cuarta capa del audit: el runtime compilado (PHP y el binario de FrankenPHP). Se comprobó
> que **Trivy no ve a PHP** — en la imagen de FrankenPHP, PHP y el servidor salen compilados
> del source, no figuran como paquete, y Trivy no los matchea contra ninguna CVE DB (no detectó
> PHP2Shell en la imagen vulnerable). `composer`/`yarn audit` tampoco (PHP no es un paquete).
> El único rastro era `deps report` mostrando el bump de imagen cada ~45 días, sin marca de
> seguridad. La capa nueva lee las versiones pinneadas en el `FROM` del backend y las compara
> contra el upstream: PHP contra su rama en php.net (chequeo **duro**, falla el audit si hay un
> patch más nuevo), FrankenPHP contra su último release de GitHub (aviso **blando**, no falla).
> No es advisory-matching ni detección de lo no publicado — avisa cuando el upstream ya publicó
> el patch. El parseo del `FROM` tiene guardas contra falso verde: si no puede verificar (base
> que no es frankenphp, tag ilegible, o versión que no figura en php.net), avisa y saltea; nunca
> reporta "al día" sin confirmarlo.

> **Worker mode de FrankenPHP: ON por defecto en prod (fix de un apagado silencioso).** La
> imagen `frankenphp_prod` siempre horneó `FRANKENPHP_CONFIG=import worker.Caddyfile`, pero
> `.env.example` shipeaba `FRANKENPHP_CONFIG=` vacío en el `env_file` base. Ese env_file aplica
> a TODOS los entornos y pisa el `ENV` de la imagen (`environment:`/`env_file:` ganan sobre el
> `ENV` horneado), así que worker mode venía APAGADO en prod sin ningún error: `/health` daba ok
> igual. Se quitó la variable del template; ahora gana el valor de la imagen (dev=clásico,
> prod=worker). Opt-out deliberado a clásico: `FRANKENPHP_CONFIG=` vacío en el `environment:` de
> `docker-compose.prod.yml`, NUNCA en `.env` (ver `backend/docs/production.md`).

**Acción requerida en el fork**

- **Worker mode — borrar `FRANKENPHP_CONFIG` del `.env` del host.** El fix saca la variable de
  `.env.example`, pero tu `.env` real es gitignored: si lo copiaste de un `.env.example` viejo,
  todavía tiene la línea `FRANKENPHP_CONFIG=` y seguirá apagando worker mode. Borrala en **los dos**
  `.env` que importan: el local y el del **host en el VPS** (el que lee `scripts/deploy.sh`). Verificá
  después del deploy que worker arrancó: `docker logs <app>-backend-1 2>&1 | grep -i worker` debe
  mostrar el arranque del worker. Si querés seguir en clásico a propósito, movelo al `environment:`
  de `docker-compose.prod.yml` (no al `.env`).
- Audit de runtime: ninguna. `scripts/oliva/deps.sh` es OLIVA-owned y baja con el merge. El próximo
  `./oliva deps audit` del fork corre también la capa de runtime; como el `FROM` del backend
  también es owned, el fork hereda el mismo pin de PHP/FrankenPHP y verá lo mismo que Oliva.

**Qué cambió**

- Worker mode: se quita `FRANKENPHP_CONFIG=` de `.env.example` (y del `.env` de desarrollo del repo).
  `backend/frankenphp/worker.Caddyfile` fija `FRANKENPHP_LOOP_MAX 500` explícito (era el default
  implícito del runtime). Guard nuevo en CI (job `prod-config`: el stack prod no debe resolver
  `FRANKENPHP_CONFIG=''`) y en `verify.sh` (step `prod-worker`: la imagen prod hornea el valor).
  `backend/docs/production.md`: nota de opt-out corregida.
- `scripts/oliva/deps.sh`: capa `runtime` nueva (`check_runtime` + `check_php_runtime` duro +
  `check_frankenphp_runtime` blando), cableada en `audit` (afecta el exit code vía PHP) y en
  `report` (informativa). FrankenPHP usa `curl -L`: `dunglas/frankenphp` hace 301 redirect.
- `deps.sh` ahora localiza sus libs por `BASH_SOURCE` (no `$0`) y el dispatcher va detrás de una
  guarda `[[ BASH_SOURCE == $0 ]]`, para poder sourcear el archivo y testear las funciones con
  tags fabricados. Sin cambio de comportamiento al ejecutarlo normalmente.
- Docs: README §3 y `docs/oliva/actualizaciones.md` pasan de tres a cuatro capas; se corrige el
  texto que atribuía el runtime de PHP a Trivy.

## 1.4.2 — 2026-10-23

> Cron en prod: el scheduler se activa con `COMPOSE_PROFILES` en el `.env` del host, no
> editando `deploy.sh`. Hasta acá el script le decía al fork "agregá `--profile cron` al up"
> (un archivo OLIVA-owned que el fork no debe tocar), y una app con tareas en el crontab y sin
> el profile declarado deployaba sin scheduler, sin ningún error.
>
> `down` de los scripts: bajaba con `COMPOSE_PROFILES=cron`, que reemplaza los profiles del
> `.env`: cualquier servicio de otro profile quedaba corriendo con la versión vieja después del
> deploy. Hoy no le pega a ningún fork (en shared-infra no hay servicios de `queues` en prod),
> pero sí al `worker` de prod que viene (va detrás de `queues`). Ahora baja con `--profile '*'`.
>
> Constraints de composer: `doctrine-migrations-bundle` y `maker-bundle` no tenían techo
> (`>=3.7.1`, `>=1.68`), y migrations-bundle 4.0 ya existe. Hoy no entraba solo porque pide
> PHP 8.4 y doctrine-bundle 3. Ahora llevan techo, y un guard frena cualquier constraint sin techo.

**Acción requerida en el fork**

- Si el fork usa cron (tiene tareas en `backend/scheduler/crontab`): asegurar
  `COMPOSE_PROFILES=cron` (o `queues,cron`) en el `.env` de cada host donde deploye, y
  conviene dejarlo también en su `.env.example` para que un host nuevo lo herede. Si no
  está, el próximo `deploy.sh` lo avisa al final con un bloque `!! CRON INACTIVO`.
- Si el fork no usa cron: ninguna.
- Constraints: nada a mano si el fork no tocó esas dos líneas de `backend/composer.json`. El
  merge las trae con techo y `sync.sh locks` refresca el `content-hash` del lock (no cambia
  versiones). Si el fork tiene deps **propias** sin techo, `sync.sh locks` aborta y las lista:
  ponerles techo y volver a correrlo. El CI del fork también las marca (job `composer-constraints`).

**Qué cambió**

- `scripts/lib/cron-guard.sh` (nuevo): `warn_if_cron_inactive`, le pregunta a Compose
  (`config --services`) si el scheduler entra en el `up`; si no entra y el crontab tiene
  tareas, imprime un aviso. No aborta el deploy.
- `scripts/deploy.sh`, `scripts/deploy-staging.sh`: llaman al aviso al final; el mensaje
  final de `deploy.sh` ya no pide editar el script.
- `scripts/deploy.sh`, `deploy-staging.sh`, `down.sh`, `down-staging.sh`: el `down` corre con
  `--profile '*'` en vez de `COMPOSE_PROFILES=cron`. Baja todos los servicios con profile,
  incluidos los que agregue el fork. Sin `-v`, como siempre: los volúmenes no se tocan.
- `backend/composer.json`: `doctrine/doctrine-migrations-bundle` `>=3.7.1` → `^3.7.1`,
  `symfony/maker-bundle` `>=1.68` → `^1.68`. `bump-after-update` se queda (ver `AGENTS.md`).
- `scripts/oliva/unbound-constraints.php` (nuevo) + `require_bounded_constraints` en `lib.sh`:
  aborta `deps.sh update` y `sync.sh locks` si hay constraints sin techo en `require` o
  `require-dev`. Job de CI nuevo `composer-constraints`.
- `deps.sh update`: el resumen marca `⇑ MAJOR` los saltos de major (en 0.x, de minor), que
  solo pueden venir de deps transitivas.
- `AGENTS.md`, `.env.example`: documentan `COMPOSE_PROFILES` del host como el mecanismo.

## 1.4.1 — 2026-10-23

> Fix del extension point de PHP (`backend/php-extensions.txt`): con el driver buildx del CI
> (`docker-container`) todo fork con extensiones fallaba con `exit 100`
> (`mkstemp /tmp/apt.sig.* Permission denied`). finanzas-ong estaba rojo así desde 1.1.0.

**Acción requerida en el fork**

Ninguna obligatoria: el fix es transparente (baja con el `backend/Dockerfile`).

- Opcional, si el fork tiene una PECL con el formato viejo (`redis-6.2.0`): pasarla al nombre
  PIE (`phpredis/phpredis:6.2.0`) para no depender de pecl.php.net. El comentario de cabecera
  de `php-extensions.txt` del fork quedó viejo (Oliva no toca ese archivo para no generarle
  conflictos); la sintaxis vigente está en el comentario del extension point en `backend/Dockerfile`.
- Después del push del sync, mirar que el CI del fork quede verde: `./oliva doctor` ahora lo muestra.

**Qué cambió**

- `backend/Dockerfile`: `php-extensions.txt` entra por bind-mount en vez de `COPY --link` a
  `/tmp` (el `--link` dejaba `/tmp` en 755 con el driver del CI; el driver `docker` local no lo
  reproduce). Líneas con `/` (`vendor/paquete:versión`) se instalan con PIE.
- `scripts/oliva/verify.sh`: paso `[ci-build]`, rebuildea el backend con el driver del CI. Solo
  corre si `php-extensions.txt` tiene extensiones; si no, se saltea solo.
- `./oliva doctor`: muestra el último run del CI en `main` (solo si `gh` está instalado y logueado).

## 1.4.0 — 2026-10-23

> Capa agéntica: entry point `./oliva` + migración de los docs agénticos a `AGENTS.md`
> (formato abierto, vendor-neutral). Los dos ejes van juntos porque ambos tocan el mismo
> archivo SHARED (`CLAUDE.md` → `AGENTS.md`): hacerlo en dos releases sería pagar el mismo
> conflicto dos veces. Detalle completo: `docs/roadmap/epics/E-capa-agentica.md`.

**Acción requerida en el fork**

1. **Antes de resolver el merge**, en el fork (para que git vea el rename en ambos lados
   y mergee el contenido en vez de tratarlo como borrado + archivo nuevo):
   ```bash
   git mv CLAUDE.md AGENTS.md
   git mv claude-commands.md agent-commands.md
   git commit -m "chore: renombrar docs agénticos antes del sync de Oliva 1.4.0"
   ```
2. **Sync.** Baja `./oliva` (CLI, nuevo — entra a `scripts/oliva/owned-paths.txt` como
   OLIVA-owned), el `CLAUDE.md` nuevo (ahora es el stub de una línea `@AGENTS.md` — también
   OLIVA-owned, nunca se vuelve a editar) y los cambios de `AGENTS.md`/`agent-commands.md`
   (SHARED → resolver a mano, igual que siempre). El `agent-commands.md` de Oliva declara el
   prefijo de los comandos de chat una sola vez arriba; si el fork usa un prefijo distinto de
   `claude`, es la única línea a tocar.
3. **Después del merge:**
   ```bash
   mv rules-claude.md AGENTS.local.md
   ```
   (está gitignored → no viene en el merge, no genera conflicto; actualizar también la línea
   en `.gitignore` si el fork la tiene copiada en vez de heredada).
4. **Chequeos de inicio de sesión.** Si el fork tenía el bloque de 7 comandos pegado en su
   propio `AGENTS.md` (heredado de antes de esta versión), reemplazarlo por `./oliva doctor`.
5. **Verificar en la sesión siguiente** (gate de carga efectiva — es un fallo mudo si no se
   chequea): abrir sesión nueva en el repo, correr `/context` y confirmar que `AGENTS.md`
   aparece bajo "Memory files". Si no aparece, el agente dejó de leer la guía operativa y
   nadie se entera sin este chequeo.

**Qué cambió**

- **`./oliva`** (nuevo): dispatcher puro sobre `scripts/oliva/*.sh` y `scripts/*.sh`, con
  `exec` para propagar argumentos/exit codes verbatim. `oliva doctor` colapsa los 7 chequeos
  de sanidad en una llamada read-only (ningún paso lo aborta, ni con Docker abajo).
- **`AGENTS.md`** (antes `CLAUDE.md`) y **`agent-commands.md`** (antes `claude-commands.md`):
  mismo contenido, renombrados vía `git mv` para que el merge en forks sea limpio. Formato
  abierto, lo leen Claude Code, Codex, Cursor, Gemini CLI, Copilot, Aider, Zed y otros.
- **`CLAUDE.md`** (nuevo, stub OLIVA-owned): una línea, `@AGENTS.md` — import de Claude Code.
  Necesario porque Claude Code lee `AGENTS.md` nativo solo si no hay `CLAUDE.md` ni
  `CLAUDE.local.md` en el cwd ni en ningún directorio por encima; sin el stub, un `CLAUDE.md`
  de más arriba en el filesystem tapa la guía del repo en silencio.
- **`rules-claude.md` → `AGENTS.local.md`**: mismo mecanismo (gitignored, lectura explícita),
  solo cambia el nombre.
- `scripts/oliva/owned-paths.txt`: `oliva` y `CLAUDE.md` (stub) pasan a OLIVA-owned; la nota
  SHARED ahora dice `AGENTS.md`/`agent-commands.md`.

## 1.3.0 — 2026-10-22

> Feature: "el aviso por advisory". Chequeo de CVEs fuera del ciclo de 45 días, y una
> capa nueva que antes no miraba nadie: los CVEs del SO y los binarios DENTRO de las
> imágenes base (Trivy). Nada que instalar en el host: Trivy corre como contenedor.

**Acción requerida en el fork**

1. **Sync.** Baja `scripts/oliva/deps.sh` (nuevos subcomandos `audit` y `scan-images`),
   el job `image-scan` del CI y `.trivyignore`. `.gitignore` y `CLAUDE.md` son SHARED →
   resolver a mano el merge (agregar la línea `.oliva/` al `.gitignore` y el renglón de
   `deps.sh audit` en "Chequeos de sanidad").
2. **Correr el primer audit:** `scripts/oliva/deps.sh audit`. Baja la DB de Trivy y escanea
   las 5 imágenes base. Deja la fecha en `.oliva/audit-state` (gitignored, por-repo). De ahí
   en más, `scripts/oliva/deps.sh due` avisa cuando pasaron >7 días sin audit.
3. **(Opcional) Si un CVE HIGH/CRITICAL con fix es infixable** (espera rebuild del upstream)
   o no aplica a la app: anotarlo en `.trivyignore` con su justificación, para que no siga
   marcando. Trivy ya filtra por `--ignore-unfixed`, así que esto es excepcional.
4. **(Opcional) Apagar el scan en CI** si molesta en un fork puntual:
   `gh variable set OLIVA_CI_SKIP --body trivy` (se concatena con los otros tokens, ej. `schema trivy`).

**Qué cambió**

- `scripts/oliva/deps.sh`: subcomando **`audit`** (solo CVEs, a demanda: `composer audit` +
  `yarn audit` + Trivy sobre las imágenes base) y **`scan-images`** (solo Trivy, lo usa el CI).
  `due` ahora también reporta la frescura del audit (umbral `OLIVA_AUDIT_DUE_DAYS`, default 7).
  `report` incluye la sección de Trivy. Trivy pinneado en `TRIVY_VERSION` (0.72.0; nunca < 0.71.1
  por el incidente de supply-chain de la v0.69.4).
- `.github/workflows/ci.yml`: job **`image-scan`** (report-only, no rompe `main`; opt-out
  `OLIVA_CI_SKIP=trivy`). Usa el mismo Trivy pinneado vía `docker run`, no la `trivy-action`.
- `.trivyignore` (nuevo, SHARED) y `.gitignore` (`.oliva/`).
- **Por qué una sola fuente por capa y no varias:** las bases de advisories de paquetes
  (Packagist/GHSA/OSV/NVD) se alimentan entre sí → apilarlas sobre el mismo lock es redundante.
  La robustez viene de cubrir capas distintas; la única descubierta eran las imágenes. Detalle en
  `docs/oliva/actualizaciones.md`.

## 1.2.0 — 2026-10-22

> Bump de dos imágenes base que llegaron a EOL: Node y RabbitMQ. Node es un swap
> limpio (rebuild y listo). RabbitMQ **solo** necesita acción manual en un fork que
> ya corra un nodo con datos persistidos de un 3.x — ver abajo.

**Acción requerida en el fork**

1. **Sync + rebuild del frontend** (Node 20 → 24). Es un swap de imagen base, sin acción
   manual: `scripts/oliva/sync.sh` baja el `frontend/Dockerfile` nuevo y el rebuild usa
   node 24. Verificar con `scripts/oliva/verify.sh` (su `prod-build` corre el `vite build`
   sobre node 24).
2. **RabbitMQ 3 → 4 — depende de si el fork tiene un nodo con datos:**
   - **El fork NUNCA activó el profile `queues`** (no hay nodo ni volumen `*_rabbitmq_data`):
     **ninguna acción**. Un nodo 4.0 fresco arranca con todos los feature flags enabled.
   - **El fork SÍ corre RabbitMQ con un volumen poblado de un 3.x:** ANTES de swappear la
     imagen (es decir, con el nodo **todavía en 3.13** corriendo), habilitar todos los
     feature flags estables:
     ```bash
     docker compose exec rabbitmq rabbitmqctl enable_feature_flag all
     ```
     Recién después sync + recrear el container. Si no, el nodo 4.0 **se niega a bootear**
     con un *required feature flag* sin habilitar, y no deja rastro obvio. El tag viejo
     `3-management` ya resolvía a 3.13.7, que es la única versión desde la que 4.0 soporta
     upgrade directo — no hay salto intermedio que dar.
   - **Si el fork usaba classic mirrored queues (HA policies):** 4.0 las **eliminó**. Migrar
     a quorum queues antes de subir. Los transports de ejemplo de Oliva
     (`ingest`/`enrich`/`failed`) son classic queues normales, no mirrored → no les afecta.

**Qué cambió**

- `frontend/Dockerfile`: imagen base `node:20-slim` → **`node:24-slim`**. Node 20 quedó EOL
  el 2026-04-30. Se eligió 24 ("Krypton", Active LTS) y no 26, que salió este mes como
  *Current* y todavía no es LTS. Verificado: runtime `v24.22.1`, `verify.sh` 8/8 (el
  `vite build` de prod corre sobre node 24 sin cambios).
- `docker-compose.yml`: `rabbitmq:3-management` → **`rabbitmq:4-management`** (4.4.0). El 3.x
  está EOL desde 2024-09. Verificado levantando el profile `queues`: nodo 4.4.0 healthy
  (`rabbitmq-diagnostics ping`) y el worker de Symfony Messenger conecta por AMQP y declara
  las colas `ingest`/`enrich` sin errores. La extensión `php-amqp` habla AMQP 0-9-1, que no
  cambió entre 3 y 4, así que no hay bump de dependencias PHP.

## 1.1.5 — 2026-10-22

> ⚠️ **Release de seguridad. Syncear y rebuildear cuanto antes.** Parchea dos RCE sin
> autenticación (CVSS 9.2) que afectan a todo fork que corra la imagen base anterior.

**Acción requerida en el fork**

1. **Sync + rebuild, y RECREAR los containers — no basta un `restart`.** El parche no toma
   efecto en procesos vivos: un `docker compose restart` deja los workers de FrankenPHP
   sirviendo el PHP viejo, sin dejar rastro. `./scripts/deploy.sh` ya hace
   `down --remove-orphans` antes del `up`, así que alcanza con eso. En dev:
   `docker compose up -d --build --force-recreate`.
2. **Borrar `PHP_VERSION` del `.env.backend` del fork** (si lo tiene). `.env.backend` es un
   path SHARED: el sync NO lo baja solo, hay que hacerlo a mano. No hace falta reemplazarlo
   por nada — la versión de PHP la fija el tag de la imagen base en `backend/Dockerfile`, que
   es la única fuente de verdad y baja con el sync.
3. **Destrackear `backend/config/reference.php`:** `git rm --cached backend/config/reference.php`.
   La línea del `.gitignore` baja con el sync (también SHARED → resolver a mano), pero el
   `rm --cached` hay que correrlo en cada fork. El archivo se queda en disco y se regenera
   solo; no se pierde nada.
4. **Verificar:** `scripts/oliva/verify.sh`. El step nuevo `[php-version]` falla si lo que
   corre no es el PHP pineado — es lo que confirma que el parche realmente se aplicó.

**Qué cambió**

- `backend/Dockerfile`: imagen base `dunglas/frankenphp:1.13.1-php8.3.35` →
  **`1.13.2-php8.3.36`**. PHP 8.3.36 (security release del 2026-10-21) parchea **PHP2Shell**
  (CVE-2026-109618 + CVE-2026-109619), dos RCE sin auth, CVSS 9.2. No es un CVE de
  espectador: el 109619 es estado de request stale que un worker reusa en el request
  siguiente, y `frankenphp_prod` corre worker mode.
- Se eligió FrankenPHP **1.13.2** y no el bump mínimo `1.13.1-php8.3.36` (que existe) porque
  1.13.2 es a su vez un security release y 2 de sus 4 vulns propias aplican a esta topología:
  fuga de fragmentos del input del cliente anterior vía `error_get_last()`/`libxml_get_errors()`
  en worker mode (GHSA-4gfw-9v29-gp9h) y thread pool ocupable por un cliente sin auth que
  encola requests y se desconecta (GHSA-fq24-r53r-xcx3). Sus upgrade notes son todas de
  static builds (glibc 2.28, assets de macOS) → no aplican, acá se usa la imagen Docker.
  Riesgo de regresión bajo: patch dentro del mismo minor.
- **Sin cambios de dependencias.** `composer.json` ya pedía `php: >=8.3.31`, así que 8.3.36
  lo cumple sin tocar `composer.lock`. Al ser el mismo minor el ABI de Zend no cambia: las
  extensiones por PIE (`apcu`, `amqp`, `xdebug`) recompilan igual, sin cambiar sus pines.
- `.env.backend`: **eliminada `PHP_VERSION`**, que no consumía nadie (ni el Dockerfile —no
  tiene `ARG`—, ni compose, ni el código, ni el CI) y estaba 23 patches atrás. El problema no
  era el valor viejo: se lee como "la versión de PHP del proyecto", así que al parchear un CVE
  se bumpea esa variable, se ve el número correcto y se cree que el fix se aplicó.
- `scripts/oliva/verify.sh`: step nuevo **`[php-version]`** (después de `[up]`). Compara el
  `PHP_VERSION` del container contra el pin del `Dockerfile`, y falla también si el tag deja de
  pinear un patch exacto. Un build verde no prueba que estés parcheado si el `up` reusó un
  container vivo. Mismo criterio que `[mercure]`: cada incidente pasado se vuelve una
  assertion.
- `.gitignore`: **`backend/config/reference.php` destrackeado.** Es auto-generado por
  `cache:clear` solo para autocompletado del IDE (nada en runtime lo lee), pero estaba
  trackeado y cada build lo reescribía → todo `verify.sh` dejaba sucio un archivo commiteado
  y bloqueaba a `release.sh`, que exige árbol limpio. La copia que había en git además quedó
  stale (listaba `when@development`, un entorno que el proyecto ya no usa).

## 1.1.4 — 2026-10-22

**Acción requerida en el fork**

Ninguna en el código. Rebuild (`docker compose build` / `./scripts/deploy.sh`). Relevante sobre
todo para forks con extensiones propias en `backend/php-extensions.txt` (ej. finanzas-ong: bcmath).

**Qué cambió**

- `backend/Dockerfile`: fix de orden en el stage base. El `RUN` de PIE (amqp/apcu) **purga el
  toolchain de compilación** (`$PHPIZE_DEPS`) al terminar. En 1.1.3 ese RUN quedó ANTES del
  extension point del fork (`install-php-extensions $exts`), que necesita `gcc` para compilar sus
  extensiones → un fork con algo en `php-extensions.txt` fallaba el build con `gcc: not found`
  (`exit 127`). Oliva/crypto-pulse no lo notaron porque su `php-extensions.txt` está vacío. Ahora
  el RUN de PIE va ÚLTIMO en el stage base, después del extension point, así todos los
  `install-php-extensions` corren con el toolchain presente y la purga limpia al final.

## 1.1.3 — 2026-10-22

**Acción requerida en el fork**

Ninguna en el código (el `backend/Dockerfile` es de Oliva y baja con el sync). Solo
rebuildear: `docker compose build` (dev) o `./scripts/deploy.sh` (VPS).

**Qué cambió**

- `backend/Dockerfile`: **`amqp`, `apcu` y `xdebug` migradas de PECL a PIE** (`php/pie`). El
  band-aid de 1.1.2 (pinear `install-php-extensions`) NO alcanzó: las extensiones con versión
  pineada se siguen bajando de `pecl.php.net`, que está en phase-out e intermitente → el CI
  seguía rompiendo con `exit 100` (ahora en `xdebug`). PIE baja de Packagist/GitHub, nunca toca
  `pecl.php.net`. La imagen oficial de PIE se monta solo en build-time
  (`--mount=type=bind,from=ghcr.io/php/pie:1.5.3-bin`), no queda en la imagen final. amqp suma
  `librabbitmq-dev` como dep de build. Versiones pineadas exactas, idénticas a antes
  (amqp 2.2.0, apcu 5.1.28, xdebug 3.5.3).
- `install-php-extensions` (mlocati 2.12.3) queda SOLO para lo que no pasa por pecl: `@composer`
  y las bundled de PHP (`intl`/`opcache`/`pdo_pgsql`/`zip`).
- **Punto de extensión del fork (`backend/php-extensions.txt`) sigue usando
  `install-php-extensions`.** Para extensiones bundled de PHP (bcmath, gmp, …) no hay problema.
  Si un fork agrega ahí una extensión PECL y el build flakea, migrar esa a `pie install` también.
- Verificado con build `--no-cache` del target `frankenphp_dev`: las 3 compilan vía PIE
  (0 menciones de pecl.php.net), cargan en runtime con las versiones correctas, amqp linkea
  `librabbitmq.so.4`, y el toolchain de build queda purgado.

## 1.1.2 — 2026-10-22

**Acción requerida en el fork**

Ninguna en el código (el `backend/Dockerfile` es de Oliva y baja con el sync). Solo
rebuildear: `docker compose build` (dev) o `./scripts/deploy.sh` (VPS). Esto
destraba los builds limpios desde cero, que estaban rotos por `install-php-extensions
... exit code 100`.

**Qué cambió**

- `backend/Dockerfile`: `install-php-extensions` pasa a pinearse fresco desde
  `mlocati/php-extension-installer:2.12.3` (en vez del que viene congelado en la imagen
  base). El viejo bajaba siempre la lista REST de metadata de `pecl.php.net` y rompía con
  `exit 100` ahora que ese endpoint está en phase-out (PECL deprecado, RFC
  `adopt_pie_deprecate_pecl`). El 2.12.x solo la consulta cuando hace falta.
- **Deuda viva — TODO(PIE):** esto es un band-aid; seguimos en PECL. La salida definitiva
  es migrar los `install-php-extensions` a `pie install vendor/pkg`. Bloqueado hoy porque
  PIE solo tiene publicado `xdebug`, no `amqp` ni `apcu`. Migrar el día que esos dos estén
  disponibles como paquetes PIE.

## 1.1.1 — 2026-10-21

**Acción requerida en el fork**

Ninguna. En el VPS, el primer `./scripts/deploy.sh` posterior ya limpia las imágenes viejas
sin tag que se hayan acumulado.

**Qué cambió**

- `scripts/lib/docker-prune.sh`: `deploy.sh`, `deploy-staging.sh` y `deps.sh update` borran al
  final las imágenes sin tag y la caché de build de más de 7 días (`OLIVA_NO_PRUNE=1` para saltear).

## 1.1.0 — 2026-10-21

**Acción requerida en el fork**

1. **Primer sync con las herramientas.** Este es el merge que trae `scripts/oliva/`. Si el
   fork todavía no las tiene, el merge se hace a mano una única vez:
   `git fetch oliva-upstream && git switch -c chore/oliva-sync-1.1.0 && git merge oliva-upstream/main`.
   De ahí en más: `scripts/oliva/sync.sh start`.
2. **Imágenes por proyecto.** Los compose ahora nombran las imágenes
   `${COMPOSE_PROJECT_NAME}-<servicio>:<dev|prod|staging>`. Si el fork agregó un servicio
   propio con `image:` (no de Docker Hub) o tocó algún `image:` en su override, pasarlo a la
   misma convención. Nunca un tag fijo: es global al host y otra app lo pisa.
3. **Red por proyecto.** `app_network` ya no tiene `name:` fijo (pasa a `<project>_app_network`).
   Si el fork tiene `name: app_network` en algún archivo propio, sacarlo.
4. **`frontend/yarn.lock` versionado.** El build ahora usa `--frozen-lockfile`. Después del
   merge: `scripts/oliva/sync.sh locks` (genera el lock contra el `package.json` del fork),
   verificar que `frontend/yarn.lock` ya no está en el `.gitignore` y commitearlo.
5. **Dev local:** `docker compose down && docker compose up -d --build`. Las imágenes
   `app-*-dev:1.0` y la red `app_network` quedan huérfanas: borrarlas cuando **ninguna** app
   las use (`docker image rm app-backend-dev:1.0 app-frontend-dev:1.0`, `docker network rm app_network`).
6. **VPS (en el próximo deploy, no antes):** `./scripts/deploy.sh` construye `<app>-backend:prod`
   y `<app>-frontend:prod` y recrea los containers. Volúmenes, red y alias no cambian (dependen
   de `-p`, que es el mismo). Después: `docker image rm app-backend-prod:1.0 app-frontend-prod:1.0
   app-backend-staging:1.0 app-frontend-staging:1.0` cuando ninguna app del VPS siga sin syncear.
7. **Extensiones PHP propias → `backend/php-extensions.txt`.** Si el fork había agregado
   extensiones en `backend/Dockerfile` (finanzas-ong: `bcmath`), ese archivo es de Oliva y en
   el merge **hay que sacarlas de ahí y listarlas en `backend/php-extensions.txt`** (una por
   línea), antes de tomar el Dockerfile de Oliva. Si no, la imagen se construye sin ellas.
8. **Chequeos de inicio de sesión.** Agregar al `CLAUDE.md` del fork, en "Chequeos de sanidad":
   `scripts/oliva/sync.sh check` y `scripts/oliva/deps.sh due`.

**Qué cambió**

- Nombres de imagen y red derivados del project name (fin de las colisiones entre apps).
- `scripts/lib/project-guard.sh`: `deploy*.sh`/`down*.sh` abortan si el project pertenece a
  otro checkout y rechazan nombres `*-staging`.
- `frontend/yarn.lock` versionado + `--frozen-lockfile`.
- `backend/php-extensions.txt`: extensiones PHP propias de la app sin tocar el Dockerfile.
- Extensiones PECL y composer fijados (`amqp-2.2.0`, `apcu-5.1.28`, `xdebug-3.5.3`, composer `2.10.3`).
- `frontend/Caddyfile`: `trusted_proxies static private_ranges` (backport de finanzas-ong `a42aced`):
  detrás del reverse-proxy compartido, el backend recibe la IP real del cliente.
- Sistema de actualización: `OLIVA_VERSION`, `docs/oliva/` (este archivo y `actualizaciones.md`),
  `scripts/oliva/{sync,deps,verify,release}.sh`, `scripts/oliva/owned-paths.txt`.
