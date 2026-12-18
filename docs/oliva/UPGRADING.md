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

> **The oldest sections (before 1.12.0) live in `UPGRADING-archive.md`** (since 1.15.0). This file stays
> under 48 KB: a sync engine released before 1.15.0 dies silently on a larger one with a recent git
> (exit 141, X46), and `release.sh` refuses to publish it. When it grows, move the oldest sections
> there, unchanged.

## 1.15.1

> **Security patch release.** PHP 8.3.38 on FrankenPHP 1.14.2 (both security releases of 2026-12-17),
> Debian's fixes in the backend image, Symfony 7.4.27 (the 2026-12-16 advisories, 41 of them on 7.4.24), the
> Mercure hub 1.1.9 and the frontend's tooling, within their ranges; three more publicly known secret values
> refused (X53: see the `[host]` action).

**Action required in the app**

- [merge] If `backend/composer.json` conflicts on `phpunit/phpunit` (your own updates raised its floor too), keep
  the higher one (`^12.5.50` or yours), then run `locks`.
- [merge] Run `scripts/oliva/sync.sh locks` as the sync says: it brings the packages Oliva ships to Symfony
  7.4.27. It never moves the Symfony packages only your app requires (`symfony/mailer`, `symfony/mime`,
  `symfony/telegram-notifier`…), and the 2026-12-16 advisories cover some of those too. If it ends with "Found N
  security vulnerability advisories", finish and merge the sync, then run `scripts/oliva/deps.sh update` (your whole
  lock within its ranges, `verify`, a commit on its own branch). If an advisory is still listed after that, a
  package holds Symfony back: `composer why-not <package> 7.4.27` names it.
- [decision] PHPUnit 12.5.50 no longer requires `myclabs/deep-copy`, so a lock without another package
  needing it drops it. If your own tests use `DeepCopy\…`, add it: `composer require --dev myclabs/deep-copy`.
- [host, guard: env] Three more values are refused as publicly known (X53): `ChangeMe` and
  `ChangeThisMercureHubJWTSecretKey` (both in `backend/docs/production.md`, which every app has) and Mercure's
  own documented default, `!ChangeThisMercureHubJWTSecretKey!`. A host whose `.env` holds one of them as a secret
  has its deploy stopped before `down` (`APP_SECRET is a publicly known value → ./oliva env init`), and the hub
  and the production backend refuse to start on it. On that host: `./oliva env init` (it generates a new value;
  the Mercure key pair stays equal), then deploy. What was signed with the old value stops verifying once (for
  `APP_SECRET`, Symfony's signed URLs, remember-me cookies, CSRF tokens of forms already open).

**What changed**

- **PHP 8.3.37 → 8.3.38, FrankenPHP 1.14.0 → 1.14.2** (`backend/Dockerfile`). PHP fixes 15 vulnerabilities
  (on thread-safe builds like FrankenPHP's, an argument ending mid-character hung `escapeshellarg()` threads);
  FrankenPHP 1.14.1 and 1.14.2 fix 16 of their own, worker mode among them (`SID` and `php://input` leaking
  between requests). New 400s for request targets that bypassed Caddy path rules (`x:admin`, an encoded `?`,
  a `..` in a `root` built from the request) and a 408/400 for a body that cannot be read whole: none applies
  to Oliva's Caddyfile (fixed `root`, no worker `match`). A deploy recreates the containers, which is what
  makes it take effect; `verify` step `php-version` checks the running PHP matches the pin.
- **`apt-get upgrade` in the backend image**: Debian's fixes published since the FrankenPHP image was built
  (the base has 2 HIGH with a fix, the built image 0). PHP and FrankenPHP are not Debian packages: they move
  only with the `FROM`. `deps.sh audit` still scans the base, so it lists what the upgrade fixed:
  `docs/oliva/actualizaciones.md`, "The image you build", says how to scan what runs, and the cache limit.
- **supercronic v0.2.46 → v0.2.52, verified by its sha256** (X50): a release asset replaced upstream now fails
  the build instead of being baked into every image. Its Go findings go from 20 to 6 HIGH; the 6 left are Go
  1.27.4's `net/http` (fixed in Go 1.27.5, published 2026-12-10, after v0.2.52), waiting on a supercronic
  release. Oliva runs it with no HTTP listener (no `-prometheus-listen-address`): read, not measured.
- **Symfony 7.4.24 → 7.4.27** (dev and prod images). Most fixes touch features Oliva does not enable
  (HttpCache, sessions in Redis/PDO, remember-me, login links, RedirectController); the ones that matter
  for every app: the client IP behind a trusted proxy (a hop like `unknown` in `X-Forwarded-For` now stops
  the client IP there; an app that trusts the `Forwarded` header, which Oliva does not, gets a 400 on one
  it cannot parse instead of a fallback), multipart uploads (`FileBag`), routing that could bypass
  `access_control`. Oliva's own configuration
  resolves the same before and after (every bundle's `debug:config`, the router, the parameters and the
  services, dev and prod). An app's routes, firewall and trusted-proxy setup are its own: its tests say.
- **The Mercure hub v1.1.6 → v1.1.9, plus `apk upgrade`** (`realtime/Dockerfile`). 1.1.7 fixed five
  advisories (subscribers exhausting the hub's memory, disk or CPU; costly URL Patterns), 1.1.9 HTTP/3
  subscriptions and bolt's history cleanup; Go 1.27.5 and Alpine's fixes take the hub from 25 HIGH/CRITICAL
  (v1.1.6's image) to 0 (the hub built from v1.1.9). Oliva's hub keeps its configuration (compatibility mode 8: the image's `deprecated_*` build tags are
  unchanged; bolt capped at `REALTIME_HISTORY_SIZE`, 1000, below Mercure's own new default of 10,000). The cap was
  and stays approximate: bolt trims on a share of publishes (measured, both versions). What may reach an app's
  own code: a publish whose `id` is not printable ASCII now gets a 400, and a subscribe request's topics (URL
  Patterns, URI templates) may total 8 KiB, with costly regexp groups refused. Oliva's publishing (the relay, no
  custom `id`) and its demo use none of these.
- **`apk upgrade` in the gateway and in the frontend's production image** (both `FROM caddy:2.11.9`), as in the
  hub: their Alpine findings go to 0 HIGH. Hygiene, not an urgent fix: Caddy is a static binary that uses none of
  those packages, and its own 10 HIGH (Go) stay until Caddy's next release. About 8 MB more per image.
- **Three publicly known secret values added to the list** (`scripts/oliva/known-public-secrets.sha256`, X53):
  the list promised every value a secret ever had in a tracked file of Oliva, and two in
  `backend/docs/production.md` were missing (`ChangeMe` is not a placeholder to the check: it is case-sensitive).
  `env check`, `env init`, the hub's and the backend's entrypoints read the same list. Oliva's CI now checks that
  every secret-shaped value in a file that reaches an app is refused (`tests/known-public-secrets.sh`).
- **Frontend tooling** within `package.json`'s ranges: `cross-spawn` 7.1.2 closes the critical advisory
  (via eslint); `yarn audit` goes from 6 to 3 moderate, all `css-what` under cssnano 5 (build time only;
  its fix needs cssnano's next major). Runtime packages: `sweetalert2` 11.26.28 only.
- **`deps.sh update`** no longer dies when an update removes a package: under a UTF-8 locale its summary
  (`join` over `sort`) failed after writing the lock, before `verify`, with nothing committed. The summary
  now also lists removed packages.

## 1.15.0

> **Oliva's compose files are split by slot and level, and each app's list comes from its `.oliva-app`.**
> `compose.prod.yml`, `compose.staging.yml` and `compose.shared-infra.yml` are gone: each slot has
> `compose/<slot>/{base,dev,prod,shared,staging}.yml`, what two slots need from each other lives in
> `compose/joints/<a>+<b>/`, and `compose.base.yml` keeps the gateway and the networks. `compose.yaml`
> includes `compose.state.yml`, this app's list, rendered from `.oliva-app`. Every stack resolves exactly
> what it resolved on 1.14.2. A bare `docker compose` still works.

**Action required in the app**

- [merge, guard: compose-layout] From 1.14.2, the sync hands off to the 1.15.0 engine, which renders
  `compose.state.yml`, records `compose_layout=1.15.0` in `.oliva-app` and commits it after the merge
  (`sync: the 1.15.0 compose layout…`); nothing else to do. From 1.14.0 or 1.14.1, sync straight to
  1.15.0: the app's old engine merges and does neither, so `verify` (step `compose-layout`), `doctor` and
  both deploys say so and stop; run `./oliva init --adopt` on the sync branch, before `sync.sh verify`.
  It renders the state file and records the layout; nothing of yours moves. Do not stop at 1.14.2 on
  the way: with a recent git (2.56 measured; 2.43 is not affected) the old engines' `sync.sh start
  v1.14.2` ends silently with exit 141 right after creating its branch (X46: 1.14.2's notes are past the
  pipe buffer). If that happened, delete the branch it made and sync straight to 1.15.0.
- [merge, guard: states] An app born `--backend=custom` whose `backend/CONTRACT.md` answers `Uses queues: no` or
  `Runs scheduled tasks: no` while the queue or the scheduler is present: until now this was announced; now that a
  slot can be left out, `verify` (step `states`), `doctor` and both deploys stop on it. Answer `yes` in the card if the
  backend does use it, or leave the slot out: `./oliva slot queue absent` (or `scheduler`).
- [decision] A script or a document of your own that names `compose.prod.yml`, `compose.staging.yml` or
  `compose.shared-infra.yml` stops working (Compose: "no such file"). Use `$(./oliva compose-files
  <dev|prod|shared|staging>)` instead: the list, in its order, for this app's slots.

**Known, not fixed in this version**

- The base images carry CVEs that already have a fix (`./oliva deps audit` on 2026-12-10: composer clean; Trivy
  HIGH/CRITICAL in the FrankenPHP base, mostly `linux-libc-dev`, plus openssl, libc6 and libzstd1 behind Debian's
  security updates; Go's `stdlib` in supercronic v0.2.46; the Mercure hub v1.1.6). They are taken on in the next
  version (rebuilding on Debian's updates, supercronic v0.2.52 with a pinned checksum, Mercure v1.1.8). Nothing to
  do in the app; your own `deps.sh audit` will list them until then.

**What changed**

- The compose layout (scaffolding B1). `scripts/lib/compose-files.sh` builds every stack's list from the
  marker: per level, the gateway's file, then each present slot's, then the joints whose two slots are
  present, `compose.app.yml` last. `./oliva compose-files` keeps its interface.
- `compose.state.yml` is rendered by birth, `init --adopt` and the sync; it is never edited by hand. The
  `compose-layout` guard is red while it differs from what `.oliva-app` says, and while a file of a slot the
  app left out is still there (an app leaves a slot out at birth, `./oliva init --<slot>=absent`), and while a
  `.yml` under `compose/` is one no stack loads (not Oliva's, nor a custom backend's `dev.<slot>.yml` for slots
  that exist): before, such a file was ignored with nothing said.
- **`backend=custom`:** only the backend's dev files are the app's now (`compose/backend/dev.yml`,
  `dev.queue.yml`, `dev.scheduler.yml`, `dev.scheduler+database.yml`). `compose/backend/{base,prod,shared,staging}.yml`
  are Oliva's (the contract every backend runs under) and arrive with the sync. An app born custom on 1.15.0
  gets its dev setup in three files (backend services; the worker; the scheduler); an older custom app keeps
  its one `compose/backend/dev.yml`, which still works.
- The gateway follows the slots (scaffolding B2): each route's snippet is `gateway/slots/<slot>.<state>.caddy`,
  picked by `OLIVA_GATEWAY_<SLOT>`, which the slot's own compose file sets. Nothing changes for an app with
  every slot (identical routes; `gateway/app.d/` untouched). An absent slot's route answers 404 (JSON on the
  backend's and the hub's paths) instead of 502; a knob (`GATEWAY_*_UPSTREAM`, `STAGING_` in staging) still
  sends it elsewhere. `OLIVA_GATEWAY_*` are Oliva's: the layer guard refuses them in `compose.app.yml`.
- The environment follows the slots (scaffolding B3): an absent slot's variables are neither generated by
  `env init` nor read by `env check` (said once per slot); no JWT key pair with the backend absent. Nothing
  changes for an app with every slot.
- Every check follows the slots (scaffolding B4): what needs an absent slot's services says `SKIP (<slot> absent)`
  in `verify`, `doctor` and the deploys; the queue, realtime and cron guards are red when the app uses a slot it
  left out. The project root no longer needs `backend/` and `frontend/` (either can be absent). Nothing changes for
  an app with every slot.
- Dependency upkeep follows the slots (scaffolding B5): `deps.sh report`, `audit`, `update` and `scan-images` neither
  scan nor report an absent slot's images, runtime or packages (EOL, yarn, composer, Trivy), and say so once
  (`SKIP  absent: …`, `SKIP (frontend absent)`). A present slot whose Dockerfile is missing now makes the scan red,
  naming it, instead of a shorter list. They stop first on a broken `.oliva-app`. Nothing changes for an app with
  every slot (the same six base images).
- Birth flags (scaffolding B6): `./oliva init "Name" --<slot>=<state>` (or `--<slot> <state>`) for every slot but the
  gateway. `--<slot>=absent` leaves the slot out: its files are not in the first commit
  (`scripts/oliva/slot-absent-paths.txt`), its line is in `.oliva-app`, the README names only what the app has. The
  combination is checked before anything is written; a refusal names the flag to change. `--queue=default`,
  `--realtime=default`, `--scheduler=default` turn their profile on in `.env`; without a flag a present opt-in slot
  stays off, as before. `--demo` needs the default backend and frontend and the hub. A born app changes nothing;
  changing a slot after birth is `./oliva slot`.
- The sync keeps an absent slot absent (scaffolding B7): after the merge, its files (the same list) go back to how
  the app had them, that is not there, even when Oliva changed or added one (a modify/delete conflict is settled, and
  said: `── Absent slots …`). The drift report and the dependencies line skip them; `sync.sh locks` says `SKIP yarn
  (frontend absent)` and `SKIP composer (backend absent)`. A custom backend's `.env.backend` is the app's from now on:
  the sync no longer brings Oliva's changes to it (they were FrankenPHP's, and every one was a conflict). Nothing
  changes for an app with every slot and the default backend.
- `./oliva slot` (scaffolding F): lists the slots, and moves queue, realtime, scheduler and frontend between default
  and absent after birth. Moving to default gives what a birth with the slot gives at the app's version (read from its
  tag: `git fetch oliva-upstream tag vX.Y.Z --no-tags` if it is not here); moving to absent refuses on evidence of use
  and keeps the slot's volumes. One commit each, judged by verify's checks and undone whole when red; `--yes` without
  a terminal. `doctor` names containers of the project that no stack defines (after a move pulled from elsewhere).
  The states check now names `./oliva slot <slot> absent` as the fix for a custom card answering `no`.
- `verify` stops after `compose-layout` when the app has not crossed to this layout (the layout line in `.oliva-app`,
  `compose.state.yml`, `compose.app.yml`), like it does after `states` (X49). Before, an app synced straight from
  1.14.x saw 14 red steps after the one that names `./oliva init --adopt`, each failing on a stack the crossing changes
  (and `php-version` advised a `--force-recreate` that fixes nothing). Any other `compose-layout` red (an edited Oliva
  file) still lets the other steps run.
- `sync.sh start <ref>` stops on a ref this repository does not have (X48): until now an unknown ref (a version tag
  never fetched, a typo) read as "nada para traer", exit 0, and nothing was merged. The sync fetches the `release`
  branch only, and git brings no tag with it: to sync to a version tag, `git fetch oliva-upstream tag vX.Y.Z
  --no-tags` first (the message prints it). Engines before 1.15.0 keep the old behaviour: on them, check that
  `OLIVA_VERSION` moved after a sync to a tag.
- The layer guard knows absent slots (scaffolding B8): a key on, a `depends_on` on, or a whole service named like one
  of Oliva's services this app's stack does not have (`backend:` with the backend absent, `worker:` with the queue
  absent) is refused naming the absent slot and how to bring it back, instead of Compose's "has neither an image nor
  a build context". Nothing changes for an app with every slot.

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
