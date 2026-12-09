  # Profile `queues` (your card's "Uses queues: yes"): your image runs oliva-consume.
  worker:
    image: ${COMPOSE_PROJECT_NAME}-backend:dev
    build:
      target: dev
