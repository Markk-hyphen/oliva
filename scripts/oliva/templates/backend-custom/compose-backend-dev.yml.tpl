
  # ── Your backend in development (backend=custom) ───────────────────────────────────────
  # The default backend's dev setup is gone from here: it mounted Symfony's source into /app, ran
  # as the host's user, and set FrankenPHP's options. It described the default backend, not yours.
  # What stays is what Oliva needs: every service built from backend/Dockerfile builds its `dev`
  # target, with an image name of this app's own.
  #
  # Without a mount, dev runs the code baked into the image: to see a change, rebuild
  #   docker compose up -d --build backend
  # For hot reload, mount your source over the path your image keeps it in, in the long syntax:
  #
  #   backend:
  #     volumes:
  #       - type: bind
  #         source: ./backend/src
  #         target: /app/src
  #         bind: { create_host_path: false }
  #
  # Keep `create_host_path: false`: with it, `docker compose up` fails loudly on a path that does
  # not exist. Without it (the short `- ./a:/b` syntax), Docker creates the path as an empty,
  # root-owned directory and mounts it over your image's files, which then vanish in dev and only
  # in dev. `./oliva doctor` and `./oliva verify` report such mounts.
  #
  # If your server writes files into a mounted directory, run it as your user here
  # (user: "${HOST_UID:-1000}:${HOST_GID:-1000}") so they stay yours on the host.
  migrate:
    image: ${COMPOSE_PROJECT_NAME}-backend:dev
    build:
      target: dev

  backend:
    image: ${COMPOSE_PROJECT_NAME}-backend:dev
    build:
      target: dev
    extra_hosts:
      - host.docker.internal:host-gateway

  # Profile `queues` (your card's "Uses queues: yes"): your image runs oliva-consume.
  worker:
    image: ${COMPOSE_PROJECT_NAME}-backend:dev
    build:
      target: dev

  # Profile `realtime-relay`: only if your backend hands its updates to a relay through a queue
  # (publishing straight to MERCURE_URL needs the `realtime` hub only).
  realtime-relay:
    image: ${COMPOSE_PROJECT_NAME}-backend:dev
    build:
      target: dev

  # Profile `cron` (your card's "Runs scheduled tasks: yes"): supercronic and the crontab at
  # /etc/supercronic/crontab, both in your image.
  scheduler:
    image: ${COMPOSE_PROJECT_NAME}-backend:dev
    build:
      target: dev
    command: ["supercronic", "/etc/supercronic/crontab"]
