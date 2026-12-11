# QA y staging en Oliva

Qué garantías ofrece el framework antes de que algo llegue a producción, y con qué
herramienta se obtiene cada una. Documento para humanos; los runbooks paso a paso de
deploy viven en `docs/oliva/agent-guide.md` (que es la guía operativa para agentes).

Hay **tres capas de verificación**, de la más rápida a la más completa, más una cuarta
que es responsabilidad de cada app:

| Capa | Herramienta | Dónde corre | Qué prueba |
|---|---|---|---|
| 1 | `scripts/oliva/verify.sh` | tu máquina | que el stack levanta y funciona, end-to-end |
| 2 | `.github/workflows/ci.yml` | GitHub Actions | lo mismo, en limpio, en cada push/PR |
| 3 | stack de staging | VPS (o local) | el código en un entorno igual a prod, con datos sembrados |
| 4 | collection Bruno `api/` | donde apuntes | los flujos de negocio de **tu** app (no lo shipea Oliva) |

---

## Capa 1 — `verify.sh`: el smoke test local

Un solo comando que levanta el stack y asserta 10 cosas. Es lo que se corre después de un
sync de Oliva, después de un cambio en el Dockerfile, o antes de un release.

```bash
scripts/oliva/verify.sh
```

| Step | Qué asserta |
|---|---|
| `env` | el entorno que Compose **resuelve** es sano: ningún secreto faltante, placeholder o públicamente conocido, ninguno en un archivo trackeado ni en el frontend, y la clave JWT abre con su passphrase. Fix habitual: `./oliva env init` |
| `up` | `docker compose up -d --build --wait` — todos los servicios llegan a healthy |
| `php-version` | el PHP que **corre** coincide con el pin del `Dockerfile`, y el tag pinea un patch exacto |
| `mounts` | (1.13.0) toda fuente de bind mount del stack existe, y ninguna es un directorio vacío de root que creó Docker |
| `health` | `GET /health` devuelve 200 JSON, pedido desde el contenedor del gateway (sin herramientas en la imagen del backend) |
| `mercure` | un update privado publicado al hub llega al suscriptor con token y no al anónimo |
| `migrations` | `doctrine:migrations:up-to-date` — no quedan migraciones pendientes |
| `schema` | `doctrine:schema:validate` — el schema real coincide con el mapeo |
| `tests` | (1.13.0, antes `phpunit`) `oliva-test` en el backend de dev: en el default prepara la base de test y corre PHPUnit. Sin `oliva-test`: WARN "no tests declared" |
| `prod-build` | las imágenes de **producción** buildean (no solo las de dev) |
| `gate` | (1.13.0) el gate de imagen sobre la imagen de prod recién construida: comandos presentes, sin seed ni sondas en prod, `/health` sin base, `HEALTHCHECK` que pasa, SIGTERM respetado. Los deploys corren el mismo antes de `down` |
| `prod-worker` | worker mode de FrankenPHP queda prendido en prod (la imagen lo hornea y el `.env` no lo pisa) |
| `queue` | messages routed to an asynchronous transport have a queue worker to consume them (not FrankenPHP's worker mode: that is `prod-worker`) |
| `ci-build` | solo si `backend/php-extensions.txt` tiene extensiones: rebuild con el driver buildx del CI |
| `conformance` | (1.13.0) solo con `backend=custom`: el veredicto de `./oliva conformance` para la imagen de prod actual. PASS / FAIL / WARN si no se probó esa imagen |

Con `backend=custom` (1.13.0) los steps que leen el PHP del backend default (`php-version`,
`worker-mode`, `dev-cache`, `schema`, `prod-worker`, `ci-build`) dicen
`SKIP <step> (backend=custom: outside Oliva's net)`, y una línea final los nombra. Resultados
posibles: PASS, FAIL, SKIP y WARN (avisa sin fallar).

**Cada step es un incidente pasado convertido en assertion.** Eso explica por qué hay dos
que parecen redundantes:

- `php-version` existe porque **un build verde no prueba que estés parcheado**: si el `up`
  reusó un container vivo, sus workers siguen sirviendo el PHP anterior. Es exactamente el
  modo de falla de un CVE como PHP2Shell, donde el fix solo toma efecto al recrear el
  proceso — el paso que más fácil se saltea en un apuro, y el que no deja rastro.
- `prod-build` existe porque dev y prod son stages distintos del Dockerfile: el stack de
  dev puede andar perfecto y el build de prod estar roto.

### Saltear steps: `OLIVA_VERIFY_SKIP`

```bash
OLIVA_VERIFY_SKIP="schema prod-build" scripts/oliva/verify.sh
```

Un fork puede divergir legítimamente de lo que un step espera y producir un rojo falso.
Caso real: una app con índices HNSW de pgvector creados a mano hace que
`doctrine:schema:validate` reporte drift permanente. El step se saltea, no se borra, y la
salida lo imprime como `SKIP` en vez de `PASS` para que la excepción quede a la vista.

---

## Capa 2 — CI: lo mismo, en limpio

`.github/workflows/ci.yml` corre en cada push a `main`, con **estos jobs**:

| Job | Qué hace |
|---|---|
| **Tests (smoke + PHPUnit)** | buildea las imágenes (con caché de capas de GHA), levanta los servicios, chequea alcanzabilidad HTTP y de Mercure, corre migraciones, valida el schema de Doctrine y corre PHPUnit. Si algo falla, vuelca los logs de los servicios |
| **Prod config guard** | verifica que `APP_ENV` resuelve a `prod` en el stack de producción, en backend **y** scheduler. Es un guard de configuración, no de código: nació de que la precedencia de Compose (`environment:` > `env_file:` > `ENV` de la imagen) hizo que un entorno resolviera mal en silencio |
| **Backend conformance** | since 1.12.0: builds the `prod` and `staging` backend images and runs `./oliva conformance` on them, the backend contract (`docs/oliva/backend-contract.md`) tested from outside: `/health` without the database, `oliva-migrate` (fresh, twice at once, unreachable database), no seed in production, SIGTERM, the gateway's `X-Forwarded-For` |
| **Env contract** | `./oliva env init` + `env check` sobre los stacks dev y prod, sin build. Rojo si un archivo trackeado lleva un secreto real o pisa a `.env` |
| **Composer constraints guard** | todo constraint de `composer.json` tiene techo |
| **No pipe into head** | no `cmd \| head` in Oliva's scripts: under `pipefail` it kills the script with exit 141 (friction X17) |
| **Docker Lint** | hadolint over the backend, gateway and realtime Dockerfiles |
| **Image scan** | Trivy sobre las imágenes base, report-only |

La diferencia con la capa 1 no es qué se prueba, es **dónde**: CI parte de cero, sin
imágenes cacheadas localmente ni containers vivos, así que caza lo que tu máquina esconde.

### Saltear steps: `OLIVA_CI_SKIP`

Es una **variable de repositorio** de GitHub, no un secret:

```bash
gh variable set OLIVA_CI_SKIP --body schema
```

Acepta `schema` y `tests` (o `phpunit`, su nombre anterior), con el mismo criterio que `OLIVA_VERIFY_SKIP`: la excepción
se declara una vez y queda visible, en vez de que alguien conviva con un CI rojo.

---

## Capa 3 — El stack de staging

**Qué es:** una instancia más de la app, con el **mismo build que producción** pero con
base de datos propia y desechable, y datos sembrados. Sirve para probar el código
compilado como en prod sin tocar datos reales.

No es un entorno aparte con reglas propias: es **una app más** en el host, con su propio
project name (`-p <app>-staging`), así que convive con producción sin interferir.

### Cómo se diferencia de producción

Staging es un stage del Dockerfile que **extiende** el de prod:

```
prod  →  staging
```

Y le cambia tres cosas:

1. `APP_ENV=staging`.
2. **Borra el `.env.local.php` horneado por prod.** Prod compila el entorno con
   `composer dump-env prod`; heredar ese archivo pisaría el `APP_ENV` de staging. Hay que
   borrarlo *antes* del install para que el entorno se resuelva en runtime.
3. **Instala también las dependencias de dev.** Por eso staging tiene
   `doctrine:fixtures:load`, `phpunit` y Foundry, y prod no: viven en `require-dev`.
4. **Trae `oliva-seed`** (since 1.12.0), the backend contract's seed entrypoint. It is copied in
   `staging` and `dev` only, never in `prod`.

### Levantarlo

```bash
./scripts/deploy-staging.sh
```

Hace, en orden: `git pull` (salteable con `SKIP_PULL=1`) → `down` → `up -d --build` del stack
`staging` (`./oliva compose-files staging`) y `--wait` (el servicio `migrate` migra la base de staging antes que nada) →
`oliva-seed` (since 1.12.0: `fixtures:load` with the `staging` group, purge then load).

Para reiniciar con datos frescos sin volver a traer código: `SKIP_PULL=1 ./scripts/deploy-staging.sh`.

Para bajarlo: `./scripts/down-staging.sh`. **Nunca borra volúmenes** (no pasa `-v`), así
que la DB desechable sobrevive; para purgarla de verdad: `docker compose -p <app>-staging $(./oliva compose-files staging) down -v`.

### Seeding: Foundry + Doctrine Fixtures

Las fixtures se agrupan por entorno con `FixtureGroupInterface`. Las de Oliva
(`backend/src/DataFixtures/AppFixtures.php`) declaran los grupos `staging` y `dev`, y
`deploy-staging.sh` carga solo `--group=staging`.

Los grupos son lo que hace seguro el `fixtures:load`: **la carga purga la base**, y eso es
inocuo en staging justamente porque su DB es desechable. La misma orden contra la base de
producción sería destructiva — por eso prod no tiene ni el comando (no instala dev deps).

### Un gotcha de precedencia que ya costó caro

`compose/backend/prod.yml` (y el del scheduler) hardcodea `environment: APP_ENV=prod`. En Compose,
`environment:` > `env_file:` > `ENV` de la imagen — así que ese valor pisaba el
`.env.staging` **y** el `ENV` del Dockerfile, pese a que el nivel staging se apila encima.
Síntoma real: `fixtures:load` fallaba con "command not defined", porque `prod` no está en
`bundles.php`. Por eso `compose/<slot>/staging.yml` fija `environment: [APP_ENV=staging]`
explícito en backend y scheduler.

Regla general para diagnosticar cualquier env var que no toma el valor esperado: primero
`docker exec <c> printenv VAR` y `docker compose ... config` (para ver de qué capa sale),
recién después editar algo.

> El `staging.yml` de cada slot usa `env_file: !override` para **reemplazar** la lista del
> base en vez de concatenarla, de modo que quede `[.env, .env.backend, .env.staging]` y
> `.env.staging` cargue último. Oliva requires **Docker Compose ≥ 2.26.0** (since 1.14.0).

---

## Capa 4 — Flujos de negocio: la collection Bruno (por app)

El health check confirma que el proceso arranca; **no** confirma que el dominio funcione.
Esa es la última capa, y Oliva no la shipea: los requests son 100% específicos de cada
app. La convención es una collection [Bruno](https://www.usebruno.com/) en `api/`, que se
corre contra el entorno recién levantado y verifica login + los flujos de dominio.

> **Deuda conocida:** Bruno **escribe de vuelta** al archivo del environment en disco
> cuando editás una variable desde la UI o cuando un script `post-response` hace
> `bru.setVar(...)`. Como los `environments/*.bru` están trackeados en git, cada sesión de
> testeo real ensucia archivos commiteados con valores efímeros (ids de fixtures, montos
> de prueba). Mitigación hoy: `git checkout -- api/` después de testear. El fix pensado —
> clonar los environments a copias `*.local.bru` gitignoreadas, mismo patrón que
> `.env.example` → `.env` — está pendiente de implementar en Oliva.

---

## Qué NO cubre esto

Para no leer más garantías de las que hay:

- **No hay tests de navegador ni end-to-end.** Las capas 1-3 prueban que el stack levanta y
  responde; el frontend solo se verifica en que buildea y sirve.
- **No hay gate de cobertura.** PHPUnit corre, pero nada falla por cobertura baja.
- **No hay tests de carga ni de performance.**
- **The worker's round trip is not tested on every run.** Since 1.8.0 every environment has a
  production worker, and `verify`/CI check it structurally (it resolves, it is healthy, nothing
  routed is left without it). That a dispatched message is actually handled was proven once,
  when it was built (`docs/roadmap/epics/E-queue-slot.md`); it would need a dispatch entry
  point in every app.
- **Two clauses of the backend contract are declared, not tested.** That the backend trusts
  `X-Forwarded-For` only from the gateway, and that a request in flight finishes on SIGTERM:
  the conformance suite prints them as declared on every run, and they are measured for the
  default at each release (`docs/oliva/backend-contract.md`).
- **El audit de CVEs depende de que alguien lo corra.** `./oliva doctor` avisa a los 7 días
  (`deps.sh audit`: composer, yarn, Trivy y el runtime de PHP), pero nada lo ejecuta solo ni
  bloquea un deploy.
- **`env check` no valida credenciales externas.** Un slot reemplazado (una base compartida o
  gestionada) se anuncia como `REPLACED`; que su usuario y password sean correctos lo sabe quien
  lo provee, no Oliva.
