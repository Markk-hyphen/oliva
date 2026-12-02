# Backend contract card: Control App

Control App was born with its own backend (`./oliva init --backend=custom`, Oliva
1.12.1, 2026-11-27). This card says where the backend stands against Oliva's backend
contract (`docs/oliva/backend-contract.md`), for you and for Oliva's tools, which read it: `doctor`,
`verify` and the deploys report what is still `pending`, and the declarations at the end decide
which checks apply.

**How to fill it.** Go through each clause, make the backend honour it, then change its
`Status: pending` to `Status: done`. Keep the `Status:` and declaration lines exactly as they are
and change only their values; every other line is yours to write (how your backend does it,
links, notes).

## What you took on, and what Oliva still does

- **Yours from now on:** everything inside `backend/`: the backend's dependencies and their
  security updates, its tests, its schema and migrations, the safety of its seed. Oliva's
  dependency cycle, CVE audit and syncs do not reach inside it. A sync never writes in `backend/`.
- **Still Oliva's:** the gateway (routing, security headers), the database and the broker,
  deploys and staging, and testing your backend **from outside** against this contract: the image
  gate on every deploy, before anything is stopped, and `./oliva conformance` whenever you run it.
- **Checks that read PHP** (Doctrine, PHPUnit, the PHP version…) say
  `SKIP (backend=custom: outside Oliva's net)`. They are not broken and not yours to fix: they
  belong to the default backend.
- **A birth choice:** going back to the default backend later means a new app, since the schema
  and the data belong to the backend.

## Mandatory clauses

A deploy stops when one of these fails. The image gate checks the first five on every deploy.

### Image
Status: done

`backend/Dockerfile` builds the targets `prod`, `staging` and `dev`. The scaffold already has them
as aliases of one stage, `app`: filling `app` is enough.

### Server
Status: done

The image's default command serves plain HTTP on port 80. `GET /health` answers `200` with
`Content-Type: application/json` and a JSON body, **without touching the database** or anything
else, and without authentication. It is liveness: a database that is down must not make it fail.
The image declares a `HEALTHCHECK` that calls `/health` with a tool the image has: the worker and the
realtime relay wait for a healthy backend, and a deploy waits for it.

### Migrate
Status: done

An executable `oliva-migrate` in every target. It waits for the database (`DATABASE_URL`), applies
the schema and exits: `0` when the schema is current (a second run changes nothing), non-zero on
any failure, within 120 s when the database never answers. Two runs at once must be safe.

### Seed
Status: done

An executable `oliva-seed` in `staging` and `dev`, **never in `prod`**. It replaces the data with
known data (seeding twice gives the same data). With nothing to seed, one that says so and exits
`0` is fine.

### Signals
Status: done

On `SIGTERM` the server exits within 10 s, by itself (not killed). Every deploy sends it.

## Recommended clauses

Unmet, Oliva warns on every run; the stack still works.

### Logs
Status: done

The server writes to stdout/stderr, requests included.

### Database URL
Status: done

It reads a plain `postgresql://user:password@host:port/db` URL, with no driver-specific parameters.

### Trusted hosts
Status: done

In production it refuses a request whose `Host` is not the app's domain (and keeps `localhost`,
which the healthcheck uses).

### Error envelope
Status: done

Errors on `/api` are JSON: `{"error": "<message>", "status": <code>}`, the shape of the gateway's.

### Tests
Status: done

An executable `oliva-test` in the `dev` (and `staging`) image runs the backend's tests and exits
non-zero when one fails. `./oliva verify` and CI run it when it exists.

### Probes
Status: done

In `staging` and `dev` only: `oliva-probe client-ip <peer> <xff>` prints the client address the
backend resolves for a request from `<peer>` carrying `X-Forwarded-For: <xff>`, and
`GET /_oliva/slow?ms=N` answers `200` after `N` ms. With them, `./oliva conformance` tests the two
clauses below; without them, it reports them as declared, not tested.

## Declared

Nothing outside your code can prove these in general: you state them. Trusted proxies and
draining are tested through the probes when you provide them.

### Trusted proxies
Status: done

The client address comes from `X-Forwarded-For` only when the request comes from the gateway
(the app's private network); from anywhere else the header is ignored.

### Draining
Status: done

A request in progress when `SIGTERM` arrives completes before the server exits.

### Request isolation
Status: done

Nothing one request leaves in memory reaches the next one.

## Declarations

Oliva cannot read these from your code, so it asks. Answer each with `yes` or `no`. They decide
which services and checks apply: `yes` with the matching profile off stops a deploy (messages would
pile up, or updates go nowhere); `no` with it on is reported as inconsistent.

Uses queues: no
Publishes realtime: no
Runs scheduled tasks: no

- `Uses queues: yes` → the `queues` profile, `RABBITMQ_DSN`, and `oliva-consume` in your image.
- `Publishes realtime: yes` → the `realtime` profile (the hub); your backend POSTs updates to
  `MERCURE_URL` with a JWT signed by `MERCURE_PUBLISHER_JWT_KEY`. Only if it hands them to a relay
  through a queue instead: the `realtime-relay` profile too, and `oliva-relay` in your image.
- `Runs scheduled tasks: yes` → the `cron` profile and `supercronic` in your image, with a crontab
  at `/etc/supercronic/crontab`.

## Notes

The control backend of Oliva's own CI (tests/custom-backend): Python and psql, no framework. It exists so the custom-backend path is exercised on every push.
